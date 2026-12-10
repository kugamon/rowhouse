/**
 * GridLookup — the typeahead behind lookup and owner cells.
 *
 * Every search runs in user mode through GridSecurity, so it returns only
 * records the user can see (sharing) on objects and name fields the user can
 * read (CRUD and FLS). The field must be a lookup or owner column of the named
 * configuration that this user may set (HR-6): one they may edit, or one they
 * may fill in on a new row, since Salesforce lets some fields be set only as
 * a record is created (a detail's master, a line item's Price Book Entry).
 * The client names a column, never an object.
 *
 * The term is a bind variable with LIKE wildcards escaped (TC-021), matched
 * anywhere in the name. A contains-match cannot use the name index, so on an
 * object with millions of rows it is slower than Salesforce's own search
 * (SOSL); SOSL was not used because it misses records created in the last few
 * seconds and returns nothing for custom objects that do not allow search.
 *
 * PRICE BOOK ENTRIES
 * A product has one entry in each price book and, where the org has more than
 * one currency, in each currency, all under the product's name; and Salesforce
 * accepts on a line item only an active entry of its parent's own price book
 * and currency. So a search of price book entries offers active entries only,
 * says which price book (and currency) each is in, and, where the row's parent
 * is known and has a price book (the record of the page the grid is on, or
 * the row a child table is under), offers that price book's entries alone,
 * in the parent's currency.
 */
public with sharing class GridLookup {
    public static final Integer MAX_RESULTS = 20;
    public static final Integer MAX_TERM = 255;
    /** Names one call looks up: a paste or an import asks again for more. */
    public static final Integer MAX_NAMES = 200;
    /** Records one call reads: enough to tell one record of a name from several. */
    public static final Integer MAX_NAMED = 1000;
    /** The object whose records are searched as PRICE BOOK ENTRIES above says. */
    private static final String PRICE_BOOK_ENTRY = 'PricebookEntry';
    /** A parent's price book, and an entry's: the same field name on both. */
    private static final String PRICE_BOOK_FIELD = 'Pricebook2Id';
    /** A record's currency, in an org with more than one. */
    private static final String CURRENCY_FIELD = 'CurrencyIsoCode';

    /**
     * The records with exactly these names, for a lookup cell given a name
     * (pasted, or in an imported file) instead of a record: { lower-case
     * name: [{ id, name }] }. A name no record has is left out; two records
     * of one name are both there, so the browser can say the name is not
     * enough. Read in user mode, like the typeahead, from the column's
     * targets (or users and queues, for an owner); the field must be a
     * lookup or owner column of this grid that the user may set (HR-6).
     */
    public static Map<String, List<Map<String, String>>> namesFor(
        String configName,
        String fieldName,
        List<String> names
    ) {
        GridConfig.Definition def = GridConfig.forUser(configName);
        GridConfig.Column column = settableLookup(def, fieldName);
        Schema.SObjectType objectType = GridDescribe.typeFor(def.objectApiName);
        GridPaths.FieldPath fp = GridPaths.resolve(objectType, column.field);
        Set<String> wanted = new Set<String>();
        for (String n : names == null ? new List<String>() : names) {
            if (String.isNotBlank(n) && n.trim().length() <= MAX_TERM) {
                wanted.add(n.trim());
            }
        }
        if (wanted.size() > MAX_NAMES) {
            throw new GridException('At most ' + MAX_NAMES + ' names can be looked up at once.');
        }
        Map<String, List<Map<String, String>>> out = new Map<String, List<Map<String, String>>>();
        if (wanted.isEmpty()) {
            return out;
        }
        List<String> exact = new List<String>(wanted);
        if (column.type == 'owner') {
            addNamed(
                out,
                GridSecurity.query(
                    'SELECT Id, Name FROM User WHERE IsActive = true AND UserType IN (\'Standard\', \'PowerPartner\')' +
                        ' AND Name IN :names LIMIT ' +
                        MAX_NAMED,
                    new Map<String, Object>{ 'names' => exact }
                ),
                'Name'
            );
            addNamed(
                out,
                GridSecurity.query(
                    'SELECT Id, Name FROM Group WHERE Type = \'Queue\' AND Name IN :names' +
                        ' AND Id IN (SELECT QueueId FROM QueueSobject WHERE SobjectType = :objectName) LIMIT ' +
                        MAX_NAMED,
                    new Map<String, Object>{ 'names' => exact, 'objectName' => GridDescribe.apiName(fp.holder) }
                ),
                'Name'
            );
            return out;
        }
        for (Schema.SObjectType target : fp.field.getDescribe().getReferenceTo()) {
            Schema.SObjectField name = GridDescribe.nameField(target);
            if (name == null || !GridSecurity.canRead(target) || !GridSecurity.canRead(name)) {
                continue;
            }
            String nameApi = GridDescribe.apiName(name);
            addNamed(
                out,
                GridSecurity.query(
                    'SELECT Id, ' +
                        nameApi +
                        ' FROM ' +
                        GridDescribe.apiName(target) +
                        ' WHERE ' +
                        nameApi +
                        ' IN :names LIMIT ' +
                        MAX_NAMED,
                    new Map<String, Object>{ 'names' => exact }
                ),
                nameApi
            );
        }
        return out;
    }

    /** Each record under its name, lower case: SOQL compares names without regard to case. */
    private static void addNamed(Map<String, List<Map<String, String>>> out, List<SObject> rows, String nameApi) {
        for (SObject r : rows) {
            String name = (String) r.get(nameApi);
            if (name == null) {
                continue;
            }
            String key = name.toLowerCase();
            if (!out.containsKey(key)) {
                out.put(key, new List<Map<String, String>>());
            }
            out.get(key).add(new Map<String, String>{ 'id' => r.Id, 'name' => name });
        }
    }

    public static List<Map<String, String>> search(String configName, String fieldName, String term) {
        return search(configName, fieldName, term, null, null, null);
    }

    /**
     * The same, for a cell whose row has a parent: the row a child table is
     * under (its tab and that row's Id), or the record of the page the grid
     * is on. Only a search of price book entries reads it, and only through
     * the server's own scope (GridChildTables.scopeFor,
     * GridFilters.recordScope), which refuses a tab or a record that is not
     * this grid's.
     */
    public static List<Map<String, String>> search(
        String configName,
        String fieldName,
        String term,
        String parentLink,
        String parentId,
        String pageRecordId
    ) {
        GridConfig.Definition def = GridConfig.forUser(configName);
        GridConfig.Column column = settableLookup(def, fieldName);
        Schema.SObjectType objectType = GridDescribe.typeFor(def.objectApiName);
        // A lookup of the grid's object, or of a parent record (GridPaths).
        GridPaths.FieldPath fp = GridPaths.resolve(objectType, column.field);
        Schema.SObjectField field = fp.field;
        // No name is longer than 255 characters, so neither is a useful term.
        String contains = '%' + GridDataService.escapeLike(term == null ? '' : term.trim().left(MAX_TERM)) + '%';
        if (column.type == 'owner') {
            return owners(fp.holder, contains); // the queues of the record that holds the owner
        }
        List<Map<String, String>> out = new List<Map<String, String>>();
        for (Schema.SObjectType target : field.getDescribe().getReferenceTo()) {
            Schema.SObjectField name = GridDescribe.nameField(target);
            if (
                name == null ||
                !GridSecurity.canRead(target) ||
                !GridSecurity.canRead(name) ||
                out.size() >= MAX_RESULTS
            ) {
                continue;
            }
            String nameApi = GridDescribe.apiName(name);
            String kind = target.getDescribe(SObjectDescribeOptions.DEFERRED).getLabel();
            String objectName = GridDescribe.localName(target);
            if (objectName == PRICE_BOOK_ENTRY) {
                GridChildTables.Scope scope = GridChildTables.scopeFor(def, parentLink, parentId);
                scope = scope != null ? scope : GridFilters.recordScope(def, pageRecordId);
                out.addAll(priceBookEntries(target, nameApi, contains, MAX_RESULTS - out.size(), kind, scope));
                continue;
            }
            List<SObject> rows = GridSecurity.query(
                'SELECT Id, ' +
                    nameApi +
                    ' FROM ' +
                    GridDescribe.apiName(target) +
                    ' WHERE ' +
                    nameApi +
                    ' LIKE :term ORDER BY ' +
                    nameApi +
                    ' ASC NULLS LAST, Id ASC LIMIT ' +
                    (MAX_RESULTS - out.size()),
                new Map<String, Object>{ 'term' => contains }
            );
            for (SObject r : rows) {
                out.add(result(r.Id, (String) r.get(nameApi), kind, objectName));
            }
        }
        return out;
    }

    /**
     * Price book entries by name (PRICE BOOK ENTRIES, above). Each result
     * carries `detail`, its price book and currency, for the line under its
     * name. A field the user cannot read is neither tested nor shown.
     */
    private static List<Map<String, String>> priceBookEntries(
        Schema.SObjectType entryType,
        String nameApi,
        String contains,
        Integer room,
        String kind,
        GridChildTables.Scope scope
    ) {
        Schema.SObjectField active = GridDescribe.fieldOrNull(entryType, 'IsActive');
        Schema.SObjectField book = GridDescribe.fieldOrNull(entryType, PRICE_BOOK_FIELD);
        Schema.SObjectField money = GridDescribe.fieldOrNull(entryType, CURRENCY_FIELD);
        Boolean books = book != null && GridSecurity.canRead(book);
        Boolean bookNames = books && GridSecurity.canReadName(book);
        Boolean currencies = money != null && GridSecurity.canRead(money);
        String bookName = bookNames ? GridDescribe.namePath(book) : null;

        Map<String, Object> binds = new Map<String, Object>{ 'term' => contains };
        String fields = 'Id, ' + nameApi + (bookName == null ? '' : ', ' + bookName);
        fields += currencies ? ', ' + CURRENCY_FIELD : '';
        String filter = nameApi + ' LIKE :term';
        if (active != null && GridSecurity.canRead(active)) {
            filter += ' AND IsActive = true';
        }
        SObject parent = priceBookParent(scope, currencies);
        if (parent != null && books && parent.get(PRICE_BOOK_FIELD) != null) {
            filter += ' AND ' + PRICE_BOOK_FIELD + ' = :book';
            binds.put('book', (Id) parent.get(PRICE_BOOK_FIELD));
            if (currencies && parent.getPopulatedFieldsAsMap().containsKey(CURRENCY_FIELD)) {
                filter += ' AND ' + CURRENCY_FIELD + ' = :money';
                binds.put('money', (String) parent.get(CURRENCY_FIELD));
            }
        }
        String order = nameApi + ' ASC NULLS LAST' + (bookName == null ? '' : ', ' + bookName + ' ASC NULLS LAST');
        List<SObject> rows = GridSecurity.query(
            'SELECT ' +
                fields +
                ' FROM ' +
                GridDescribe.apiName(entryType) +
                ' WHERE ' +
                filter +
                ' ORDER BY ' +
                order +
                ', Id ASC LIMIT ' +
                room,
            binds
        );
        List<Map<String, String>> out = new List<Map<String, String>>();
        String relationship = bookName == null ? null : bookName.substringBefore('.');
        for (SObject r : rows) {
            List<String> detail = new List<String>();
            SObject entryBook = relationship == null ? null : r.getSObject(relationship);
            if (entryBook != null && entryBook.get(bookName.substringAfter('.')) != null) {
                detail.add((String) entryBook.get(bookName.substringAfter('.')));
            }
            if (currencies && r.get(CURRENCY_FIELD) != null) {
                detail.add((String) r.get(CURRENCY_FIELD));
            }
            Map<String, String> found = result(r.Id, (String) r.get(nameApi), kind, PRICE_BOOK_ENTRY);
            if (!detail.isEmpty()) {
                found.put('detail', String.join(detail, ' • '));
            }
            out.add(found);
        }
        return out;
    }

    /**
     * The parent a new line item will belong to, with its price book (and
     * currency): an opportunity, a quote, an order. Null when the row has no
     * parent, the parent's object has no price book, or the user cannot read
     * it; the search is then of every price book's entries.
     */
    private static SObject priceBookParent(GridChildTables.Scope scope, Boolean currencies) {
        if (scope == null || scope.parentId == null) {
            return null;
        }
        Schema.SObjectType parentType = scope.parentId.getSObjectType();
        Schema.SObjectField book = GridDescribe.fieldOrNull(parentType, PRICE_BOOK_FIELD);
        if (book == null || !GridSecurity.canRead(parentType) || !GridSecurity.canRead(book)) {
            return null;
        }
        Schema.SObjectField money = currencies ? GridDescribe.fieldOrNull(parentType, CURRENCY_FIELD) : null;
        Boolean withCurrency = money != null && GridSecurity.canRead(money);
        List<SObject> rows = GridSecurity.query(
            'SELECT ' +
                PRICE_BOOK_FIELD +
                (withCurrency ? ', ' + CURRENCY_FIELD : '') +
                ' FROM ' +
                GridDescribe.apiName(parentType) +
                ' WHERE Id = :parentId',
            new Map<String, Object>{ 'parentId' => scope.parentId }
        );
        return rows.isEmpty() ? null : rows[0];
    }

    /**
     * Owners: active users, then queues that accept this object. Portal and
     * system users (guest, automated process, Chatter-only) cannot own
     * records, so only standard and partner users are offered. Also Change
     * Owner's search (GridOwnerService), which checks the grid first.
     */
    public static List<Map<String, String>> owners(Schema.SObjectType objectType, String contains) {
        List<Map<String, String>> out = new List<Map<String, String>>();
        for (
            SObject u : GridSecurity.query(
                'SELECT Id, Name FROM User WHERE IsActive = true AND UserType IN (\'Standard\', \'PowerPartner\')' +
                    ' AND Name LIKE :term ORDER BY Name ASC, Id ASC LIMIT ' +
                    MAX_RESULTS,
                new Map<String, Object>{ 'term' => contains }
            )
        ) {
            out.add(result(u.Id, (String) u.get('Name'), 'User', 'User'));
        }
        if (out.size() < MAX_RESULTS) {
            for (
                SObject q : GridSecurity.query(
                    'SELECT Id, Name FROM Group WHERE Type = \'Queue\' AND Name LIKE :term' +
                        ' AND Id IN (SELECT QueueId FROM QueueSobject WHERE SobjectType = :objectName)' +
                        ' ORDER BY Name ASC, Id ASC LIMIT ' +
                        (MAX_RESULTS - out.size()),
                    new Map<String, Object>{ 'term' => contains, 'objectName' => GridDescribe.apiName(objectType) }
                )
            ) {
                out.add(result(q.Id, (String) q.get('Name'), 'Queue', 'Group'));
            }
        }
        return out;
    }

    /**
     * A record's name, for a lookup cell that has its value but not its name:
     * one chosen in Salesforce's own lookup, or created from the New
     * item. The record must be one of the column's targets, read in user mode;
     * null when it cannot be read.
     */
    public static String nameOf(String configName, String fieldName, Id recordId) {
        GridConfig.Definition def = GridConfig.forUser(configName);
        GridConfig.Column column = settableLookup(def, fieldName);
        Schema.SObjectType objectType = GridDescribe.typeFor(def.objectApiName);
        // A lookup of the grid's object, or of a parent record (GridPaths).
        Schema.SObjectField field = GridPaths.resolve(objectType, column.field).field;
        if (recordId == null || !field.getDescribe().getReferenceTo().contains(recordId.getSObjectType())) {
            throw new GridException('Record ' + recordId + ' cannot be the value of ' + column.label + '.');
        }
        Schema.SObjectType target = recordId.getSObjectType();
        Schema.SObjectField name = GridDescribe.nameField(target);
        if (name == null || !GridSecurity.canRead(target) || !GridSecurity.canRead(name)) {
            return null;
        }
        String nameApi = GridDescribe.apiName(name);
        List<SObject> rows = GridSecurity.query(
            'SELECT Id, ' + nameApi + ' FROM ' + GridDescribe.apiName(target) + ' WHERE Id = :recordId',
            new Map<String, Object>{ 'recordId' => recordId }
        );
        return rows.isEmpty() ? null : (String) rows[0].get(nameApi);
    }

    /**
     * HR-6: only a lookup or owner column of this grid that this user may
     * set: edit on a record, or fill in on a new row. Some fields can only be
     * set as a record is created, so a new row's cell is searched like any other.
     */
    private static GridConfig.Column settableLookup(GridConfig.Definition def, String fieldName) {
        for (GridConfig.Column c : def.columns) {
            if (fieldName != null && c.field.equalsIgnoreCase(fieldName.trim())) {
                if ((c.editable == true || c.creatable == true) && (c.type == 'reference' || c.type == 'owner')) {
                    return c;
                }
                break;
            }
        }
        throw new GridException('This grid has no editable lookup column "' + fieldName + '".');
    }

    /**
     * One match. `kind` is what the user reads ("Account", "Queue"); `object`
     * is the local API name, which the column's referenceIcons are keyed by.
     * A price book entry also has `detail`, its price book.
     */
    private static Map<String, String> result(Id recordId, String name, String kind, String objectName) {
        return new Map<String, String>{ 'id' => recordId, 'name' => name, 'kind' => kind, 'object' => objectName };
    }
}

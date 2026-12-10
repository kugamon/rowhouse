/**
 * GridFormulas — formulas the grid works out itself: formula
 * columns, and display rules whose condition is a formula.
 *
 * The syntax is a formula field's, evaluated with Apex FormulaEval, on the
 * server, for each row as the rows are read. Measured in a Developer Edition org (API 67):
 *   - Formula.builder() builds a formula for an object and a return type;
 *     a syntax error or an unknown field throws FormulaValidationException
 *     there, which an admin sees on the Grid Admin tab;
 *   - getReferencedFields() lists the SOQL paths the formula reads
 *     (Pieces__c, Shipper__r.Name, CreatedBy.FirstName); a path
 *     through a polymorphic lookup comes back as Owner:User.Name, which SOQL
 *     cannot select without TYPEOF, so such a formula is refused;
 *   - evaluating a row that lacks one of those fields throws, and so does a
 *     division by zero: such a row gets no value (a blank cell, a rule that
 *     does not match), never a failed page;
 *   - about 0.1 ms a row (56 rows in about 5 ms).
 *
 * FORMULA FIELDS (measured)
 * A formula that reads a formula field does not read that field's value from
 * the row: the platform works the field's own formula out again, from the
 * fields THAT formula reads, down to the last one (a formula field that reads
 * a formula field needs only the fields at the bottom). getReferencedFields()
 * lists only the formula field itself, so a row read with just those paths
 * throws ("retrieved via SOQL without querying the requested field") and the
 * cell is blank, unless the grid happens to show those fields as columns.
 * So compile() also lists what each formula field reads, found by building
 * that field's own formula (describe gives its text) and following it down,
 * through lookups too. What cannot be followed is left as it was: a formula
 * field whose text cannot be built, a path through a lookup that can point to
 * more than one object, a path that crosses more lookups than SOQL allows.
 * Each part of a formula is worked out only when a row reaches it (IF, CASE),
 * so such a formula may still have a value for some rows.
 *   - A formula cannot read a global variable ($User, $Organization, $Setup):
 *     it does not build. A formula field that reads one is blank wherever a
 *     row reaches that part. (Built with global variables switched on, $User.Id
 *     is 15 characters and a record's Id 18, so OwnerId = $User.Id would be
 *     false for the owner: they stay off.)
 *
 * What a formula may read is checked here with GridSecurity, every step of a
 * path: a user who cannot read one of them does not get the formula at all
 * (GridConfig.forUser), as with a column on a field they cannot read. That
 * includes what its formula fields read.
 */
public with sharing class GridFormulas {
    /** Formulas one grid may have, columns and rules together: a 2,000-row page stays well inside the CPU limit. */
    public static final Integer MAX_FORMULAS = 10;
    /** A formula column's key in the browser: a field name cannot start with an underscore. */
    public static final String KEY_PREFIX = '_fx_';
    /** What a formula column may return, by its Formula Type. */
    public static final Map<String, FormulaEval.FormulaReturnType> RETURN_TYPES = new Map<String, FormulaEval.FormulaReturnType>{
        'text' => FormulaEval.FormulaReturnType.STRING,
        'number' => FormulaEval.FormulaReturnType.DECIMAL,
        'currency' => FormulaEval.FormulaReturnType.DECIMAL,
        'percent' => FormulaEval.FormulaReturnType.DECIMAL,
        'date' => FormulaEval.FormulaReturnType.DATE,
        'datetime' => FormulaEval.FormulaReturnType.DATETIME,
        'checkbox' => FormulaEval.FormulaReturnType.BOOLEAN
    };

    /** A global variable in a formula's text: $User.Id, $Setup.Limits__c.Maximum__c. */
    private static final Pattern GLOBAL_VARIABLE = Pattern.compile('\\$[A-Za-z]+\\.');
    /** How many formula fields deep a formula is followed: a formula field that reads one that reads one, and so on. */
    private static final Integer MAX_DEPTH = 5;
    /** The lookups one SOQL path may cross. */
    private static final Integer MAX_LOOKUPS = 5;

    /** A formula, built: the instance and the SOQL paths it reads. */
    public class Compiled {
        public FormulaEval.FormulaInstance instance;
        public List<String> paths = new List<String>();
    }

    /**
     * Build a formula for an object. Throws a GridException whose message is
     * the platform's own, in an admin's terms.
     */
    public static Compiled compile(
        Schema.SObjectType objectType,
        String source,
        FormulaEval.FormulaReturnType returnType
    ) {
        // The text is not called "formula": that name would hide the Formula class.
        if (String.isBlank(source)) {
            throw new GridException('it has no formula.');
        }
        Compiled c = new Compiled();
        try {
            c.instance = Formula.builder()
                .withType(objectType)
                .withReturnType(returnType)
                .withFormula(source.trim())
                .build();
        } catch (Exception e) {
            throw new GridException(
                'the formula does not work: ' +
                    e.getMessage() +
                    (GLOBAL_VARIABLE.matcher(source).find()
                        ? ' A grid formula cannot read global variables such as $User.'
                        : '')
            );
        }
        for (String path : c.instance.getReferencedFields()) {
            if (path.contains(':')) {
                throw new GridException(
                    'the formula reads ' +
                        path +
                        ', a field through a lookup that can point to more than' +
                        ' one object (such as an owner). A grid formula cannot read those; use the lookup\'s Id instead.'
                );
            }
            c.paths.add(path);
        }
        // What its formula fields read, which the platform works out again (see the header).
        Set<String> listed = new Set<String>();
        for (String path : c.paths) {
            listed.add(path.toLowerCase());
        }
        for (String path : new List<String>(c.paths)) {
            List<String> reads = formulaFieldReads(objectType, path);
            if (reads != null) {
                addSources(objectType, reads, c.paths, listed, 1);
            }
        }
        c.paths.sort();
        return c;
    }

    /**
     * Add the fields at the bottom of what a formula field reads: one that is
     * itself a formula field is followed down instead of listed, since the
     * platform does not read it either.
     */
    private static void addSources(
        Schema.SObjectType objectType,
        List<String> reads,
        List<String> paths,
        Set<String> listed,
        Integer depth
    ) {
        for (String path : reads) {
            List<String> deeper = depth < MAX_DEPTH ? formulaFieldReads(objectType, path) : null;
            if (deeper != null) {
                addSources(objectType, deeper, paths, listed, depth + 1);
            } else if (listed.add(path.toLowerCase())) {
                paths.add(path);
            }
        }
    }

    /**
     * The paths a formula field's own formula reads, from the grid's object:
     * Shipper__r.Rating__c, a formula field on the shipper that reads Tier__c,
     * gives Shipper__r.Tier__c. Null when the path is not a formula field, or
     * its formula cannot be built here. A path that SOQL could not select is
     * left out (a global variable, a lookup to more than one object, too many
     * lookups, a name describe does not know), so nothing is listed that
     * would stop the query or the formula.
     */
    private static List<String> formulaFieldReads(Schema.SObjectType objectType, String path) {
        Schema.SObjectField field = fieldAt(objectType, path);
        if (field == null) {
            return null;
        }
        Schema.DescribeFieldResult d = field.getDescribe();
        if (!d.isCalculated() || String.isBlank(d.getCalculatedFormula())) {
            return null;
        }
        Schema.SObjectType holder = holderOf(objectType, path);
        FormulaEval.FormulaInstance own = ownFormula(holder, d);
        if (own == null) {
            return null;
        }
        String prefix = path.contains('.') ? path.substringBeforeLast('.') + '.' : '';
        List<String> out = new List<String>();
        for (String read : own.getReferencedFields()) {
            String full = prefix + read;
            if (
                !read.startsWith('$') &&
                !read.contains(':') &&
                full.countMatches('.') <= MAX_LOOKUPS &&
                fieldAt(objectType, full) != null
            ) {
                out.add(full);
            }
        }
        return out;
    }

    /**
     * A formula field's own formula, built only to ask what it reads. Global
     * variables are switched on so that one in the text does not stop it. The
     * return type is the field's; should the platform want another for it,
     * each is tried. Null when none builds.
     */
    private static FormulaEval.FormulaInstance ownFormula(Schema.SObjectType holder, Schema.DescribeFieldResult d) {
        List<FormulaEval.FormulaReturnType> types = new List<FormulaEval.FormulaReturnType>{
            returnTypeOf(d.getType())
        };
        for (FormulaEval.FormulaReturnType other : RETURN_TYPES.values()) {
            if (!types.contains(other)) {
                types.add(other);
            }
        }
        types.add(FormulaEval.FormulaReturnType.TIME);
        for (FormulaEval.FormulaReturnType type : types) {
            try {
                return Formula.builder()
                    .withType(holder)
                    .withReturnType(type)
                    .withFormula(d.getCalculatedFormula())
                    .withGlobalVariables(FormulaEval.FormulaGlobal.values())
                    .build();
            } catch (Exception e) {
                continue; // another type, or none: the formula is then left as it was
            }
        }
        return null;
    }

    private static FormulaEval.FormulaReturnType returnTypeOf(Schema.DisplayType type) {
        switch on type {
            when BOOLEAN {
                return FormulaEval.FormulaReturnType.BOOLEAN;
            }
            when DATE {
                return FormulaEval.FormulaReturnType.DATE;
            }
            when DATETIME {
                return FormulaEval.FormulaReturnType.DATETIME;
            }
            when TIME {
                return FormulaEval.FormulaReturnType.TIME;
            }
            when CURRENCY, DOUBLE, INTEGER, LONG, PERCENT {
                return FormulaEval.FormulaReturnType.DECIMAL;
            }
            when else {
                return FormulaEval.FormulaReturnType.STRING;
            }
        }
    }

    /** The object a path's last field is on, through its lookups; null when a step is not a lookup to one object. */
    private static Schema.SObjectType holderOf(Schema.SObjectType objectType, String path) {
        Schema.SObjectType current = objectType;
        List<String> steps = path.split('\\.');
        for (Integer i = 0; i < steps.size() - 1; i++) {
            Schema.SObjectField lookup = lookupNamed(current, steps[i]);
            List<Schema.SObjectType> targets = lookup == null
                ? new List<Schema.SObjectType>()
                : lookup.getDescribe().getReferenceTo();
            if (targets.size() != 1) {
                return null;
            }
            current = targets[0];
        }
        return current;
    }

    /** The field a path ends at, or null when describe does not know the path. */
    private static Schema.SObjectField fieldAt(Schema.SObjectType objectType, String path) {
        Schema.SObjectType holder = holderOf(objectType, path);
        return holder == null
            ? null
            : GridDescribe.fieldOrNull(holder, path.contains('.') ? path.substringAfterLast('.') : path);
    }

    /**
     * Can the running user read every step of a path, such as
     * Shipper__r.Owner.Name: each lookup, the object it points to, and
     * the field at the end? A field on the object itself is one step.
     */
    public static Boolean canRead(Schema.SObjectType objectType, String path) {
        Schema.SObjectType current = objectType;
        List<String> steps = path.split('\\.');
        for (Integer i = 0; i < steps.size() - 1; i++) {
            Schema.SObjectField lookup = lookupNamed(current, steps[i]);
            if (lookup == null || !GridSecurity.canRead(lookup)) {
                return false;
            }
            List<Schema.SObjectType> targets = lookup.getDescribe().getReferenceTo();
            if (targets.size() != 1 || !GridSecurity.canRead(targets[0])) {
                return false;
            }
            current = targets[0];
        }
        try {
            return GridSecurity.canRead(GridDescribe.field(current, steps[steps.size() - 1]));
        } catch (GridException e) {
            return false;
        }
    }

    /** Every path a list of formulas reads, each once. */
    public static Boolean canReadAll(Schema.SObjectType objectType, List<String> paths) {
        for (String path : paths) {
            if (!canRead(objectType, path)) {
                return false;
            }
        }
        return true;
    }

    /**
     * A path as SOQL must name it: each relationship and the field at the end
     * by their full API names. A formula names this package's own fields
     * without the namespace, and an Apex cursor over such a name fails in a
     * namespaced org with an internal error that no catch block stops
     * (measured), so the query always gets the full names. Every name in the
     * answer comes from describe: a step that cannot be resolved throws, and
     * nothing from the formula's text reaches the query as it was written.
     * (canRead has already refused such a path, so the grid never gets here
     * with one.)
     */
    public static String qualified(Schema.SObjectType objectType, String path) {
        Schema.SObjectType current = objectType;
        List<String> steps = path.split('\\.');
        List<String> out = new List<String>();
        for (Integer i = 0; i < steps.size() - 1; i++) {
            Schema.SObjectField lookup = lookupNamed(current, steps[i]);
            List<Schema.SObjectType> targets = lookup == null
                ? new List<Schema.SObjectType>()
                : lookup.getDescribe().getReferenceTo();
            if (targets.size() != 1) {
                throw new GridException(
                    'A formula reads ' + path + ', but ' + steps[i] + ' is not a lookup to one kind of record.'
                );
            }
            out.add(lookup.getDescribe().getRelationshipName());
            current = targets[0];
        }
        // GridDescribe.field throws, naming the field, when the last step is not one.
        out.add(GridDescribe.apiName(GridDescribe.field(current, steps[steps.size() - 1])));
        return String.join(out, '.');
    }

    /** The lookup field whose relationship is named so (Account, Shipper__r), or null. */
    private static Schema.SObjectField lookupNamed(Schema.SObjectType objectType, String relationshipName) {
        String wanted = GridDescribe.withoutNamespace(relationshipName);
        for (Schema.SObjectField f : GridDescribe.fieldsFor(GridDescribe.apiName(objectType)).values()) {
            Schema.DescribeFieldResult d = f.getDescribe();
            if (
                d.getType() == Schema.DisplayType.REFERENCE &&
                d.getRelationshipName() != null &&
                GridDescribe.withoutNamespace(d.getRelationshipName()).equalsIgnoreCase(wanted)
            ) {
                return f;
            }
        }
        return null;
    }

    /** A formula's value for one row, or null when the formula cannot be worked out for it. */
    public static Object evaluate(FormulaEval.FormulaInstance instance, SObject row) {
        if (instance == null || row == null) {
            return null;
        }
        try {
            return instance.evaluate(row);
        } catch (Exception e) {
            return null; // a missing value, a division by zero: a blank cell, never a failed page
        }
    }
}

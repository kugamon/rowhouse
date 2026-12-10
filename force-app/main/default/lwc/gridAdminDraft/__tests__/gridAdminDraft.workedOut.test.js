/**
 * What a display rule can test besides a field: the grid's formula and child
 * total columns, how a rule names one, and what the server is sent for a
 * column that has no API name yet.
 */
import {
    COLUMN_REFERENCE,
    columnReference,
    newChildTotalColumn,
    newColumn,
    newFormulaColumn,
    toServer,
    withoutColumnReference,
    workedOutColumn,
    workedOutColumns
} from 'c/gridAdminDraft';

const saved = (name, more) => ({ ...newColumn(null), name, ...more });
const columns = () => [
    saved('Deals_Name', { field: 'Name' }),
    saved('Deals_Commission', { columnLabel: 'Commission', formula: 'Amount__c * 0.1', formulaType: 'currency' }),
    saved('Deals_Notes', { columnLabel: 'Notes', childTable: 'Deals_Notes_Tab', childTotal: 'count' }),
    saved('Deals_Old', { columnLabel: 'Old', formula: 'Amount__c', formulaType: 'number', inactive: true }),
    { ...newFormulaColumn(), columnLabel: 'Bonus', formula: 'Amount__c * 0.2' },
    { ...newChildTotalColumn('Deals_Lines_Tab'), childTotal: 'max', childField: 'Due__c' }
];

describe('the columns a rule can test', () => {
    it('are the formula and child total columns that are on, each named as a rule names it', () => {
        const list = columns();
        const found = workedOutColumns(list, {
            label: c => (c.childField ? 'Lines: Highest of Due' : ''),
            type: c => (c.childField ? 'date' : 'number')
        });
        expect(found).toEqual([
            { ref: 'Deals_Commission', label: 'Commission', type: 'currency', kind: 'formula' },
            { ref: 'Deals_Notes', label: 'Notes', type: 'number', kind: 'childTotal' },
            { ref: `${COLUMN_REFERENCE}${list[4]._key}`, label: 'Bonus', type: 'number', kind: 'formula' },
            {
                ref: `${COLUMN_REFERENCE}${list[5]._key}`,
                label: 'Lines: Highest of Due',
                type: 'date',
                kind: 'childTotal'
            }
        ]);
    });

    it('have a heading and a type even when nothing describes a child total', () => {
        const found = workedOutColumns([newChildTotalColumn('Deals_Lines_Tab'), newFormulaColumn()]);
        expect(found.map(w => [w.label, w.type])).toEqual([
            ['Child total', 'number'],
            ['Formula column', 'number']
        ]);
        expect(workedOutColumns(null)).toEqual([]);
    });

    it('are found by their name in any case, or by the key a rule saved in Setup may hold', () => {
        const found = workedOutColumns(columns());
        expect(workedOutColumn('deals_commission', found).label).toBe('Commission');
        expect(workedOutColumn('_fx_Deals_Commission', found).label).toBe('Commission');
        expect(workedOutColumn('_ct_Deals_Notes', found).label).toBe('Notes');
        expect(workedOutColumn(found[2].ref, found).label).toBe('Bonus');
        expect(workedOutColumn('Deals_Old', found)).toBeNull();
        expect(workedOutColumn('Amount__c', found)).toBeNull();
        expect(workedOutColumn(null, found)).toBeNull();
    });
});

describe('a column with no API name yet', () => {
    it('is named by its key, which the server is sent with it', () => {
        const list = columns();
        expect(columnReference(list[1])).toBe('Deals_Commission');
        expect(columnReference(list[4])).toBe(`@${list[4]._key}`);
        const sent = toServer({ config: {}, columns: list, rules: [], actions: [], children: [], filters: [] });
        expect(sent.columns[4].key).toBe(list[4]._key);
        expect(sent.columns[5].key).toBe(list[5]._key);
        // A saved column has its name, and a plain column is never named by a rule.
        expect(sent.columns[1].key).toBeUndefined();
        expect(sent.columns[0].key).toBeUndefined();
        expect(sent.columns[4]._key).toBeUndefined();
    });

    it('keeps the key the server gave it, for a draft that came back with one', () => {
        const held = { ...newFormulaColumn(), key: 'Deals_Commission', formula: 'Amount__c' };
        expect(columnReference(held)).toBe('@Deals_Commission');
        const sent = toServer({ config: {}, columns: [held], rules: [], actions: [], children: [], filters: [] });
        expect(sent.columns[0].key).toBe('Deals_Commission');
    });

    it('is no longer named by a rule once it is removed', () => {
        const rules = [
            { label: 'Big bonus', field: '@col9', compareField: null },
            { label: 'Bonus over budget', field: 'Budget__c', compareField: '@COL9' },
            { label: 'Large', field: 'Amount__c', compareField: null }
        ];
        const after = withoutColumnReference(rules, '@col9');
        expect(after[0]).toEqual({ label: 'Big bonus', field: null, compareField: null });
        expect(after[1]).toEqual({ label: 'Bonus over budget', field: 'Budget__c', compareField: null });
        expect(after[2]).toBe(rules[2]);
    });
});

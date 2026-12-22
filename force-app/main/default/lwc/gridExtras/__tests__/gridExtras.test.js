/**
 * A grid's icons and fiscal calendar, kept in the page's memory between opens
 * and put back into an answer the server left them out of.
 */
import { KEEP_MS, keptKey, keep, restore, forget } from 'c/gridExtras';

const FISCAL = { startMonth: 2, nameByStart: false, periods: [] };
const whole = (extra = {}) => ({
    definition: {
        name: 'Deals',
        objectApiName: 'Opportunity',
        objectIcon: 'standard:opportunity',
        columns: [
            { field: 'Name', label: 'Name', type: 'text' },
            {
                field: 'AccountId',
                label: 'Account',
                type: 'reference',
                referenceTo: ['Account'],
                referenceIcons: { Account: 'standard:account' }
            },
            {
                field: 'OwnerId',
                label: 'Owner',
                type: 'reference',
                referenceTo: ['User', 'Group'],
                referenceIcons: { User: 'standard:user', Group: 'standard:queue' }
            }
        ]
    },
    fiscal: FISCAL,
    extrasKey: '0a1b2c3d4e5f6071',
    extrasKept: false,
    page: { rows: [] },
    ...extra
});
/** The same answer as the server sends it with the icons and the calendar left out. */
const lean = (extra = {}) => {
    const full = whole();
    return {
        ...full,
        fiscal: null,
        extrasKept: true,
        definition: {
            ...full.definition,
            objectIcon: null,
            columns: full.definition.columns.map(c => {
                if (!c.referenceIcons) return c;
                const copy = { ...c };
                delete copy.referenceIcons;
                return copy;
            })
        },
        ...extra
    };
};

afterEach(() => forget());

describe('what is kept', () => {
    it('holds nothing for a grid that has not been opened', () => {
        expect(keptKey('Deals')).toBeNull();
        expect(restore('Deals', lean())).toBeNull();
    });

    it("keeps a whole answer's icons and calendar under the key it came with", () => {
        keep('Deals', whole(), 1000);
        expect(keptKey('Deals', 1000)).toBe('0a1b2c3d4e5f6071');
        expect(keptKey('Closed_Deals', 1000)).toBeNull(); // each grid its own
    });

    it('keeps nothing from an answer with no key, or with them left out', () => {
        keep('Deals', whole({ extrasKey: undefined }));
        expect(keptKey('Deals')).toBeNull();
        keep('Deals', whole({ extrasKey: '' }));
        expect(keptKey('Deals')).toBeNull();
        keep('Deals', lean());
        expect(keptKey('Deals')).toBeNull();
        keep('', whole());
        keep('Deals', null);
        keep('Deals', { extrasKey: 'k' });
        expect(keptKey('Deals')).toBeNull();
    });

    it('lets go after KEEP_MS, so a changed icon or fiscal year shows without a reload', () => {
        keep('Deals', whole(), 1000);
        expect(keptKey('Deals', 1000 + KEEP_MS - 1)).toBe('0a1b2c3d4e5f6071');
        expect(keptKey('Deals', 1000 + KEEP_MS)).toBeNull();
        expect(keptKey('Deals', 1000)).toBeNull(); // gone, not only out of date
    });

    it('takes the newer answer when the grid is opened whole again', () => {
        keep('Deals', whole(), 1000);
        keep(
            'Deals',
            whole({
                extrasKey: 'ffff000011112222',
                definition: { ...whole().definition, objectIcon: 'custom:custom57' }
            }),
            2000
        );
        expect(keptKey('Deals', 2000)).toBe('ffff000011112222');
        expect(restore('Deals', lean({ extrasKey: 'ffff000011112222' })).definition.objectIcon).toBe('custom:custom57');
    });
});

describe('an answer made whole', () => {
    it("puts back the object icon, each lookup column's icons and the calendar", () => {
        keep('Deals', whole());
        const answer = lean();
        const made = restore('Deals', answer);
        expect(made.definition.objectIcon).toBe('standard:opportunity');
        expect(made.definition.columns.map(c => c.referenceIcons || null)).toEqual([
            null,
            { Account: 'standard:account' },
            { User: 'standard:user', Group: 'standard:queue' }
        ]);
        expect(made.fiscal).toBe(FISCAL);
        // Everything else is the answer's own.
        expect(made.page).toBe(answer.page);
        expect(made.definition.columns[0]).toBe(answer.definition.columns[0]);
        expect(made.definition.columns.map(c => c.field)).toEqual(['Name', 'AccountId', 'OwnerId']);
        expect(made.extrasKey).toBe('0a1b2c3d4e5f6071');
    });

    it('leaves the answer it was given as it was', () => {
        keep('Deals', whole());
        const answer = lean();
        const before = JSON.stringify(answer);
        restore('Deals', answer);
        expect(JSON.stringify(answer)).toBe(before);
    });

    it('is not made from what was kept under another key', () => {
        keep('Deals', whole());
        expect(restore('Deals', lean({ extrasKey: 'ffff000011112222' }))).toBeNull();
        expect(restore('Deals', lean({ extrasKey: undefined }))).toBeNull();
        expect(restore('Deals', null)).toBeNull();
        expect(restore('Deals', { extrasKey: '0a1b2c3d4e5f6071' })).toBeNull();
    });

    it('still fits an answer that comes back after the time to keep has passed', () => {
        // The key was sent while it was held; the answer is for that key.
        keep('Deals', whole(), 1000);
        expect(restore('Deals', lean()).definition.objectIcon).toBe('standard:opportunity');
    });

    it('keeps a grid with no icons for its lookups, and no calendar, as it came', () => {
        keep(
            'Deals',
            whole({ fiscal: null, definition: { name: 'Deals', objectIcon: null, columns: [{ field: 'Name' }] } })
        );
        const made = restore('Deals', {
            definition: { name: 'Deals', columns: [{ field: 'Name' }] },
            extrasKey: '0a1b2c3d4e5f6071',
            extrasKept: true
        });
        expect(made.fiscal).toBeNull();
        expect(made.definition.objectIcon).toBeNull();
        expect(made.definition.columns).toEqual([{ field: 'Name' }]);
    });
});

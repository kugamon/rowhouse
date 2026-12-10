/**
 * A lookup search the grid's parent narrows: the editor sends the parent of
 * the grid's rows with its search (a child table's tab and parent row, or the
 * record of the page the grid is on), and shows what a match adds under its
 * name, as a price book entry says which price book it is in.
 */
import { createElement } from 'lwc';
import CellLookup, { SEARCH_DELAY_MS } from 'c/cellLookup';
import searchLookup from '@salesforce/apex/GridController.searchLookup';

jest.mock('@salesforce/apex/GridController.searchLookup', () => ({ default: jest.fn() }), { virtual: true });

const flush = () => new Promise(resolve => setTimeout(resolve, 0));
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
const WHOLESALE = {
    id: '01u000000000001AAA',
    name: 'Pallet Freight, Zone 1',
    kind: 'Price Book Entry',
    object: 'PricebookEntry',
    detail: 'Wholesale 2026'
};
const RETAIL = { ...WHOLESALE, id: '01u000000000002AAA', detail: 'Retail 2026' };
const OPPORTUNITY = '006000000000001AAA';

let el;
const input = () => el.shadowRoot.querySelector('input');
const options = () => [...el.shadowRoot.querySelectorAll('[role="option"]')];
const type = async text => {
    input().value = text;
    input().dispatchEvent(new CustomEvent('input', { bubbles: true, composed: true }));
    await wait(SEARCH_DELAY_MS + 20);
    await flush();
};

async function mount(props = {}) {
    el = createElement('c-cell-lookup', { is: CellLookup });
    Object.assign(el, {
        mode: 'edit',
        label: 'Price Book Entry',
        configName: 'Opportunity_Products',
        field: 'PricebookEntryId',
        ...props
    });
    document.body.appendChild(el);
    await flush();
}

beforeEach(() => {
    searchLookup.mockResolvedValue([RETAIL, WHOLESALE]);
});
afterEach(() => {
    while (document.body.firstChild) document.body.firstChild.remove();
    jest.clearAllMocks();
});

it('sends the record of the page the grid is on with its search', async () => {
    await mount({ scope: { parentLink: null, parentId: null, recordId: OPPORTUNITY } });
    await type('pallet');
    expect(searchLookup).toHaveBeenCalledWith({
        configName: 'Opportunity_Products',
        field: 'PricebookEntryId',
        term: 'pallet',
        parentLink: null,
        parentId: null,
        recordId: OPPORTUNITY
    });
});

it('sends a child table’s tab and parent row', async () => {
    await mount({ scope: { parentLink: 'Pipeline_Review_Products', parentId: OPPORTUNITY, recordId: null } });
    await type('pallet');
    expect(searchLookup).toHaveBeenCalledWith({
        configName: 'Opportunity_Products',
        field: 'PricebookEntryId',
        term: 'pallet',
        parentLink: 'Pipeline_Review_Products',
        parentId: OPPORTUNITY,
        recordId: null
    });
});

it('sends nothing more where the grid has no parent', async () => {
    await mount();
    await type('pallet');
    expect(searchLookup).toHaveBeenCalledWith({
        configName: 'Opportunity_Products',
        field: 'PricebookEntryId',
        term: 'pallet'
    });
});

it('says which price book each entry is in, under its name', async () => {
    await mount();
    await type('pallet');
    const texts = selector =>
        [...el.shadowRoot.querySelectorAll(`[role="option"] ${selector}`)].map(n => n.textContent);
    expect(texts('.slds-listbox__option-meta')).toEqual([
        'Price Book Entry • Retail 2026',
        'Price Book Entry • Wholesale 2026'
    ]);
    expect(texts('.slds-listbox__option-text')).toEqual(['Pallet Freight, Zone 1', 'Pallet Freight, Zone 1']);
    // The icon's text stays what the record is.
    expect(options()[0].querySelector('lightning-icon').alternativeText).toBe('Price Book Entry');
});

it('is accessible with the price book shown', async () => {
    await mount();
    await type('pallet');
    await expect(el).toBeAccessible();
});

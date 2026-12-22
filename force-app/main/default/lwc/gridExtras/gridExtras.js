/**
 * gridExtras — a grid's icons and fiscal calendar, kept between opens.
 *
 * Both are the same from one open to the next until an admin changes a tab or
 * the fiscal year, and reading them is a noticeable part of every open
 * (GridController.gridConfig). So the first answer that carries them is kept
 * here, in this page's memory, with the key the server gave for what they
 * depend on (`extrasKey`). The next open of that grid sends the key back;
 * while the grid still gives the same one the server leaves them out of its
 * answer (`extrasKept`), and the answer is made whole again here from what
 * was kept. The rest of the grid sees the answer it always saw.
 *
 * Kept for KEEP_MS and no longer, so a changed tab icon or fiscal year shows
 * within that time without the page being reloaded. In memory only: nothing
 * is written to the browser's storage, and a reloaded page starts empty.
 *
 * Plain functions, no component.
 */

/** How long what an answer brought is used before it is asked for again. */
export const KEEP_MS = 15 * 60 * 1000;

/** Grid Configuration name → { key, at, objectIcon, icons: { field: referenceIcons }, fiscal }. */
const kept = new Map();

/** The key to send with the next open of this grid: the one held for it, or null. */
export function keptKey(name, now = Date.now()) {
    const held = kept.get(name);
    if (!held) return null;
    if (now - held.at >= KEEP_MS) {
        kept.delete(name);
        return null;
    }
    return held.key;
}

/**
 * Keep what a whole answer brought. An answer with no key (it names nothing
 * to send back) or with the icons and calendar left out keeps nothing.
 */
export function keep(name, opened, now = Date.now()) {
    const d = opened && opened.definition;
    const key = opened && typeof opened.extrasKey === 'string' ? opened.extrasKey : '';
    if (!name || !d || !key || opened.extrasKept === true) return;
    const icons = {};
    (d.columns || []).forEach(c => {
        if (c && c.referenceIcons) icons[c.field] = c.referenceIcons;
    });
    kept.set(name, { key, at: now, objectIcon: d.objectIcon || null, icons, fiscal: opened.fiscal || null });
}

/**
 * An answer the server left the icons and the calendar out of, made whole
 * from what was kept: a new answer, the given one untouched. null when
 * nothing kept fits it, and the grid is then opened again without a key.
 */
export function restore(name, opened) {
    const held = kept.get(name);
    const d = opened && opened.definition;
    if (!held || !d || held.key !== opened.extrasKey) return null;
    return {
        ...opened,
        fiscal: held.fiscal,
        definition: {
            ...d,
            objectIcon: held.objectIcon,
            columns: (d.columns || []).map(c =>
                c && held.icons[c.field] ? { ...c, referenceIcons: held.icons[c.field] } : c
            )
        }
    };
}

/** Let go of everything kept. A page never needs to; the tests start clean with it. */
export function forget() {
    kept.clear();
}

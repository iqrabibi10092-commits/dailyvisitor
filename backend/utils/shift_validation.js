/**
 * Shared shift normalization, ServiceProviderDetail lookup, and weekday shift
 * validation/filtering helpers used across booking, resident services, and
 * provider visits endpoints.
 */

function normalizeShiftKey(raw) {
    const s = (raw || "").toString().trim().toLowerCase();
    if (!s) return "";
    if (s === "morning" || s === "morning shift") return "morning";
    if (s === "afternoon" || s === "afternoon shift") return "afternoon";
    if (s === "evening" || s === "evening shift") return "evening";
    return s;
}

function canonicalShiftTitle(raw) {
    const key = normalizeShiftKey(raw);
    if (key === "morning") return "Morning";
    if (key === "afternoon") return "Afternoon";
    if (key === "evening") return "Evening";
    const trimmed = (raw || "").toString().trim();
    return trimmed || "Morning";
}

function defaultTimesForShift(title) {
    const key = normalizeShiftKey(title);
    if (key === "afternoon") return { from_time: "12:00", to_time: "16:00" };
    if (key === "evening") return { from_time: "18:00", to_time: "22:00" };
    return { from_time: "06:00", to_time: "10:00" };
}

/**
 * Fetches offered shifts from ServiceProviderDetail joined with ProviderShift
 * for a list of ServiceProviders.provider_id values.
 *
 * Returns Map<providerId, Map<dayLower, Array<{ shift_id, title, shift_key, from_time, to_time }>>>
 * Only providers that have rows in ServiceProviderDetail appear in the outer map.
 */
async function fetchProviderOfferedShiftsMap(pool, providerIds) {
    const map = new Map();
    const cleanIds = Array.from(
        new Set(
            (providerIds || [])
                .map((id) => parseInt(id, 10))
                .filter((id) => Number.isInteger(id) && id > 0)
        )
    );

    if (cleanIds.length === 0) {
        return map;
    }

    const result = await pool.request().query(`
        SELECT
            spd.provider_id,
            spd.day_title,
            ps.shift_id,
            ps.title,
            CONVERT(varchar(5), ps.from_time, 108) AS from_time,
            CONVERT(varchar(5), ps.to_time, 108) AS to_time
        FROM ServiceProviderDetail spd
        INNER JOIN ServiceProviders sp
            ON spd.provider_id = sp.provider_id
        INNER JOIN ProviderShift ps
            ON spd.shift_id = ps.shift_id
            AND ps.provider_id = sp.user_id
        WHERE spd.provider_id IN (${cleanIds.join(",")})
        ORDER BY spd.provider_id, spd.day_title, spd.shift_id
    `);

    for (const row of result.recordset) {
        const provId = row.provider_id;
        const dayLower = (row.day_title || "").toString().trim().toLowerCase();
        if (!dayLower) continue;

        if (!map.has(provId)) {
            map.set(provId, new Map());
        }
        const dayMap = map.get(provId);
        if (!dayMap.has(dayLower)) {
            dayMap.set(dayLower, []);
        }

        const title = canonicalShiftTitle(row.title);
        const shiftKey = normalizeShiftKey(title);
        const list = dayMap.get(dayLower);
        if (!list.some((item) => item.shift_key === shiftKey)) {
            const defaults = defaultTimesForShift(title);
            list.push({
                shift_id: row.shift_id,
                title,
                shift_key: shiftKey,
                from_time: row.from_time || defaults.from_time,
                to_time: row.to_time || defaults.to_time
            });
        }
    }

    return map;
}

/**
 * Normalizes and filters a day's shift list against the provider's configured
 * ServiceProviderDetail shifts for that weekday (when configured).
 * Deduplicates by normalized shift key and never drops an active subscription day
 * if legacy data has no intersection (falls back to the provider's first offered shift).
 */
function filterDayShiftsByProviderConfig(
    rawShifts,
    offeredForDay,
    providerHasConfig,
    fallbackFromTime,
    fallbackToTime
) {
    const normalizedEntries = [];
    const seenKeys = new Set();

    const list = Array.isArray(rawShifts) ? rawShifts : [];
    for (const entry of list) {
        let title = "";
        let fromTime = null;
        let toTime = null;

        if (typeof entry === "object" && entry !== null) {
            title = canonicalShiftTitle(entry.title);
            fromTime = entry.from_time || null;
            toTime = entry.to_time || null;
        } else if (typeof entry === "string" && entry.trim().length > 0) {
            title = canonicalShiftTitle(entry);
        } else {
            continue;
        }

        const key = normalizeShiftKey(title);
        if (!key || seenKeys.has(key)) continue;
        seenKeys.add(key);

        const defaults = defaultTimesForShift(title);
        normalizedEntries.push({
            title,
            shift_key: key,
            from_time: fromTime || fallbackFromTime || defaults.from_time,
            to_time: toTime || fallbackToTime || defaults.to_time
        });
    }

    if (providerHasConfig && Array.isArray(offeredForDay) && offeredForDay.length > 0) {
        const matched = [];
        const matchedKeys = new Set();

        for (const reqShift of normalizedEntries) {
            const offered = offeredForDay.find((o) => o.shift_key === reqShift.shift_key);
            if (offered && !matchedKeys.has(offered.shift_key)) {
                matchedKeys.add(offered.shift_key);
                matched.push({
                    title: offered.title,
                    from_time: offered.from_time,
                    to_time: offered.to_time
                });
            }
        }

        if (matched.length > 0) {
            return matched;
        }

        // Legacy/corrupt row fallback: use provider's configured shift(s) for that day
        return [
            {
                title: offeredForDay[0].title,
                from_time: offeredForDay[0].from_time,
                to_time: offeredForDay[0].to_time
            }
        ];
    }

    if (normalizedEntries.length === 0) {
        const title = "Morning";
        const defaults = defaultTimesForShift(title);
        return [
            {
                title,
                from_time: fallbackFromTime || defaults.from_time,
                to_time: fallbackToTime || defaults.to_time
            }
        ];
    }

    return normalizedEntries.map((e) => ({
        title: e.title,
        from_time: e.from_time,
        to_time: e.to_time
    }));
}

module.exports = {
    normalizeShiftKey,
    canonicalShiftTitle,
    defaultTimesForShift,
    fetchProviderOfferedShiftsMap,
    filterDayShiftsByProviderConfig
};

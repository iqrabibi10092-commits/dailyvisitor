const express = require("express");
const { sql, poolPromise } = require("../db");
const {
    ATTENDANCE_STATUSES,
    DEFAULT_CONFIRMATION_TTL_SECONDS,
    getAppTodayDateString,
    formatDateYmd,
    parseSelectedDaysSafe,
    determinePaymentType,
    extractDeliveryQuantityAndRate,
    isDateScheduledForRequest,
    ensureAttendanceSchema,
    formatAttendanceRow,
    markProviderCompleted,
    confirmResidentDelivery,
    processExpiredConfirmations,
} = require("../utils/attendance_service");
const {
    fetchActivePausesMapByRequestIds,
    getTemporaryPauseStatusForDate,
} = require("../utils/temporary_pause_service");

const router = express.Router();

function resolveDaysInMonth(ym) {
    const [yearStr, monthStr] = ym.split("-");
    const year = parseInt(yearStr, 10);
    const month = parseInt(monthStr, 10);
    const totalDays = new Date(Date.UTC(year, month, 0)).getUTCDate();
    const dates = [];
    for (let day = 1; day <= totalDays; day++) {
        dates.push(`${yearStr}-${monthStr}-${String(day).padStart(2, "0")}`);
    }
    return dates;
}

/**
 * Shared monthly calendar attendance builder for both Resident and Provider Payment Calendar screens.
 */
async function buildMonthlyAttendanceCalendar(pool, { userId, role, month }) {
    await ensureAttendanceSchema(pool);
    await processExpiredConfirmations(pool);

    const targetMonth =
        month && /^\d{4}-\d{2}$/.test(month.trim())
            ? month.trim()
            : getAppTodayDateString().substring(0, 7);

    const upperRole = (role || "RESIDENT").trim().toUpperCase();
    const roleFilter =
        upperRole === "PROVIDER"
            ? "(sp.user_id = @user_id OR sr.provider_id = @user_id)"
            : "sr.resident_id = @user_id";

    // 1. Fetch all subscribed ServiceRequests for this user
    const srRes = await pool.request()
        .input("user_id", sql.Int, userId)
        .query(`
            SELECT
                sr.request_id,
                sr.resident_id,
                sr.provider_id,
                sr.sub_service_id,
                sr.start_date,
                sr.selected_days,
                sr.service_price,
                sr.price_unit,
                sr.status AS request_status,
                s.name AS subservice_name,
                s.service_name AS parent_service_name,
                s.unit AS subservice_unit,
                sp.unit_price,
                sp.user_id AS provider_user_id,
                u_prov.user_name AS provider_name,
                u_prov.user_image AS provider_image,
                u_res.user_name AS resident_name,
                u_res.user_image AS resident_image
            FROM ServiceRequests sr
            INNER JOIN ServiceProviders sp ON (sr.provider_id = sp.provider_id OR sr.provider_id = sp.user_id)
            INNER JOIN SubService s ON sr.sub_service_id = s.Id
            INNER JOIN Users u_prov ON sp.user_id = u_prov.user_id
            INNER JOIN Users u_res ON sr.resident_id = u_res.user_id
            WHERE ${roleFilter}
              AND UPPER(sr.status) IN ('ACCEPTED', 'ACTIVE')
        `);

    // 2. Fetch all DeliveryAttendances records in this month for these requests
    const attRes = await pool.request()
        .input("user_id", sql.Int, userId)
        .input("month_like", sql.VarChar(20), `${targetMonth}-%`)
        .query(`
            SELECT
                da.*,
                DATEDIFF(second, SYSUTCDATETIME(), da.confirmation_deadline) AS seconds_remaining,
                p.status AS payment_status,
                p.amount AS payment_amount,
                p.amount_paid AS payment_amount_paid
            FROM DeliveryAttendances da
            INNER JOIN ServiceRequests sr ON da.request_id = sr.request_id
            LEFT JOIN ServiceProviders sp ON (sr.provider_id = sp.provider_id OR sr.provider_id = sp.user_id)
            LEFT JOIN Payments p ON da.payment_id = p.payment_id
            WHERE ${roleFilter}
              AND CONVERT(varchar(10), da.delivery_date, 120) LIKE @month_like
        `);

    const attByKey = new Map();
    for (const row of attRes.recordset) {
        const dStr = formatDateYmd(row.delivery_date);
        attByKey.set(`${row.request_id}:${dStr}`, row);
    }

    const activePausesMap = await fetchActivePausesMapByRequestIds(
        pool,
        srRes.recordset.map((r) => r.request_id)
    );

    const monthDates = resolveDaysInMonth(targetMonth);
    const calendarDates = {};
    const flatAttendances = [];
    const summary = {
        month: targetMonth,
        confirmed_count: 0,
        auto_confirmed_count: 0,
        awaiting_resident_count: 0,
        disputed_count: 0,
        paused_count: 0,
        scheduled_count: 0,
        total_billable_amount: 0,
    };

    const requestById = new Map();
    for (const srRow of srRes.recordset) {
        if (!requestById.has(srRow.request_id)) {
            requestById.set(srRow.request_id, srRow);
        }
    }

    const seenEntries = new Set();

    for (const srRow of requestById.values()) {
        const parsed = parseSelectedDaysSafe(srRow.selected_days);
        const paymentType = determinePaymentType(srRow, parsed);
        const serviceDisplay = srRow.subservice_name || srRow.parent_service_name || "Service";
        const reqActivePauses = activePausesMap.get(srRow.request_id) || [];

        for (const dateStr of monthDates) {
            const attRow = attByKey.get(`${srRow.request_id}:${dateStr}`);
            const vEntry = parsed.visit_statuses && typeof parsed.visit_statuses === "object"
                ? parsed.visit_statuses[dateStr]
                : null;
            const tempPause = getTemporaryPauseStatusForDate(srRow.selected_days, dateStr, reqActivePauses);
            const isPausedDate = !attRow && Boolean(tempPause || (vEntry && vEntry.status === "Paused"));

            if (!attRow) {
                if (isPausedDate) {
                    const baseRow = {
                        ...srRow,
                        selected_days: JSON.stringify({
                            ...parsed,
                            visit_statuses: {},
                            temporary_pause: null,
                        }),
                    };
                    if (!isDateScheduledForRequest(baseRow, dateStr)) {
                        continue;
                    }
                } else if (!isDateScheduledForRequest(srRow, dateStr)) {
                    continue;
                }
            }

            const entryKey = `${srRow.request_id}:${dateStr}`;
            if (seenEntries.has(entryKey)) continue;
            seenEntries.add(entryKey);

            let entry;
            if (attRow) {
                const formatted = formatAttendanceRow(attRow);
                entry = {
                    ...formatted,
                    payment_type: paymentType,
                    provider_name: srRow.provider_name,
                    provider_image: srRow.provider_image || null,
                    resident_name: srRow.resident_name,
                    resident_image: srRow.resident_image || null,
                };
            } else {
                const pricing = extractDeliveryQuantityAndRate(srRow, dateStr);
                entry = {
                    attendance_id: null,
                    request_id: srRow.request_id,
                    resident_id: srRow.resident_id,
                    provider_user_id: srRow.provider_user_id,
                    sub_service_id: srRow.sub_service_id,
                    service_name: serviceDisplay,
                    delivery_date: dateStr,
                    billable_quantity: isPausedDate ? 0 : pricing.quantity,
                    unit_price: pricing.unitPrice,
                    price_unit: pricing.priceUnit,
                    applicable_charge: 0,
                    projected_charge: isPausedDate ? 0 : Number((pricing.quantity * pricing.unitPrice).toFixed(2)),
                    attendance_status: isPausedDate ? "Paused" : ATTENDANCE_STATUSES.SCHEDULED,
                    attendance_counted: false,
                    is_billable: false,
                    pause_id: isPausedDate && tempPause ? (tempPause.pause_id || null) : null,
                    pause_source: isPausedDate && tempPause ? (tempPause.pause_source || null) : null,
                    confirmation_mode: null,
                    provider_confirmed: false,
                    provider_confirmed_at: null,
                    resident_confirmed: null,
                    resident_confirmed_at: null,
                    confirmation_deadline: null,
                    seconds_remaining: null,
                    auto_confirmed_at: null,
                    dispute_reason: null,
                    payment_id: null,
                    payment_status: "Not Billable",
                    payment_type: paymentType,
                    provider_name: srRow.provider_name,
                    provider_image: srRow.provider_image || null,
                    resident_name: srRow.resident_name,
                    resident_image: srRow.resident_image || null,
                };
            }

            if (!calendarDates[dateStr]) {
                calendarDates[dateStr] = [];
            }
            calendarDates[dateStr].push(entry);
            flatAttendances.push(entry);

            if (entry.attendance_status === ATTENDANCE_STATUSES.CONFIRMED) {
                summary.confirmed_count++;
                summary.total_billable_amount = Number(
                    (summary.total_billable_amount + entry.applicable_charge).toFixed(2)
                );
            } else if (entry.attendance_status === ATTENDANCE_STATUSES.AUTO_CONFIRMED) {
                summary.auto_confirmed_count++;
                summary.total_billable_amount = Number(
                    (summary.total_billable_amount + entry.applicable_charge).toFixed(2)
                );
            } else if (entry.attendance_status === ATTENDANCE_STATUSES.AWAITING_RESIDENT) {
                summary.awaiting_resident_count++;
            } else if (entry.attendance_status === ATTENDANCE_STATUSES.DISPUTED) {
                summary.disputed_count++;
            } else if (entry.attendance_status === "Paused") {
                summary.paused_count++;
            } else {
                summary.scheduled_count++;
            }
        }
    }

    return {
        month: targetMonth,
        summary,
        dates: calendarDates,
        attendances: flatAttendances,
    };
}

// ============================================================
// 1. POST /api/attendance/provider/complete
// Step 1: Provider marks a scheduled service delivery as Complete -> 'Awaiting Resident'
// ============================================================
router.post("/provider/complete", async (req, res) => {
    try {
        const pool = await poolPromise;
        const {
            request_id,
            delivery_date,
            provider_user_id,
            reason,
            deadline_seconds,
        } = req.body;

        const effectiveProviderId =
            provider_user_id || req.headers["x-user-id"];

        const result = await markProviderCompleted(pool, {
            requestId: request_id,
            deliveryDate: delivery_date || getAppTodayDateString(),
            providerUserId: effectiveProviderId,
            reason: reason || null,
            deadlineSeconds:
                deadline_seconds != null
                    ? parseInt(deadline_seconds, 10)
                    : DEFAULT_CONFIRMATION_TTL_SECONDS,
        });

        return res.status(result.statusCode).json({
            success: result.ok,
            message: result.message,
            idempotent: Boolean(result.idempotent),
            attendance: result.attendance || null,
        });
    } catch (error) {
        console.error("POST /attendance/provider/complete error:", error);
        return res.status(500).json({
            success: false,
            message: "Server error completing delivery attendance.",
            error: error.message,
        });
    }
});

// ============================================================
// 2. POST /api/attendance/resident/confirm
// Step 2: Resident confirms Delivered (true) or Not Delivered (false -> Disputed)
// ============================================================
router.post("/resident/confirm", async (req, res) => {
    try {
        const pool = await poolPromise;
        const {
            request_id,
            delivery_date,
            resident_user_id,
            delivered,
            reason,
        } = req.body;

        const effectiveResidentId =
            resident_user_id || req.headers["x-user-id"];

        const result = await confirmResidentDelivery(pool, {
            requestId: request_id,
            deliveryDate: delivery_date,
            residentUserId: effectiveResidentId,
            delivered,
            reason: reason || null,
        });

        return res.status(result.statusCode).json({
            success: result.ok,
            message: result.message,
            already_finalized: Boolean(result.already_finalized),
            attendance: result.attendance || null,
            payment_id: result.payment_id || null,
        });
    } catch (error) {
        console.error("POST /attendance/resident/confirm error:", error);
        return res.status(500).json({
            success: false,
            message: "Server error confirming resident delivery.",
            error: error.message,
        });
    }
});

// ============================================================
// 3. POST /api/attendance/run-auto-confirm
// Triggers expired 24-hour auto-confirmations immediately using SQL Server SYSUTCDATETIME()
// ============================================================
router.post("/run-auto-confirm", async (_req, res) => {
    try {
        const pool = await poolPromise;
        const processed = await processExpiredConfirmations(pool);
        return res.status(200).json({
            success: true,
            auto_confirmed_count: processed.length,
            records: processed,
        });
    } catch (error) {
        console.error("POST /attendance/run-auto-confirm error:", error);
        return res.status(500).json({
            success: false,
            message: "Server error running auto-confirmation.",
            error: error.message,
        });
    }
});

// ============================================================
// 4. GET /api/attendance/resident/:userId
// Returns Resident's pending ('Awaiting Resident') and recent delivery confirmations
// ============================================================
router.get("/resident/:userId", async (req, res) => {
    try {
        const userId = parseInt(req.params.userId, 10);
        if (!userId || isNaN(userId)) {
            return res.status(400).json({ success: false, message: "Valid resident user ID is required." });
        }

        const pool = await poolPromise;
        await ensureAttendanceSchema(pool);
        await processExpiredConfirmations(pool);

        const result = await pool.request()
            .input("resident_id", sql.Int, userId)
            .query(`
                SELECT
                    da.*,
                    DATEDIFF(second, SYSUTCDATETIME(), da.confirmation_deadline) AS seconds_remaining,
                    u_prov.user_name AS provider_name,
                    u_prov.user_image AS provider_image,
                    p.status AS payment_status
                FROM DeliveryAttendances da
                INNER JOIN Users u_prov ON da.provider_user_id = u_prov.user_id
                LEFT JOIN Payments p ON da.payment_id = p.payment_id
                WHERE da.resident_id = @resident_id
                ORDER BY
                    CASE WHEN da.attendance_status = N'Awaiting Resident' THEN 0 ELSE 1 END,
                    da.delivery_date DESC,
                    da.updated_at DESC
            `);

        const attendances = result.recordset.map((row) => ({
            ...formatAttendanceRow(row),
            provider_name: row.provider_name || "Provider",
            provider_image: row.provider_image || null,
        }));

        const pendingConfirmations = attendances.filter(
            (a) => a.attendance_status === ATTENDANCE_STATUSES.AWAITING_RESIDENT
        );

        return res.status(200).json({
            success: true,
            pending_count: pendingConfirmations.length,
            pending_confirmations: pendingConfirmations,
            attendances,
        });
    } catch (error) {
        console.error("GET /attendance/resident/:userId error:", error);
        return res.status(500).json({
            success: false,
            message: "Server error fetching resident delivery confirmations.",
            error: error.message,
        });
    }
});

// ============================================================
// 5. GET /api/attendance/provider/:userId
// Returns scheduled services for Provider's customers on a target date (?date=YYYY-MM-DD)
// ============================================================
router.get("/provider/:userId", async (req, res) => {
    try {
        const providerUserId = parseInt(req.params.userId, 10);
        if (!providerUserId || isNaN(providerUserId)) {
            return res.status(400).json({ success: false, message: "Valid provider user ID is required." });
        }

        const targetDate =
            formatDateYmd(req.query.date) || getAppTodayDateString();
        const pool = await poolPromise;
        await ensureAttendanceSchema(pool);
        await processExpiredConfirmations(pool);

        const srRes = await pool.request()
            .input("provider_uid", sql.Int, providerUserId)
            .input("target_date", sql.Date, targetDate)
            .query(`
                SELECT
                    sr.request_id,
                    sr.resident_id,
                    sr.provider_id,
                    sr.sub_service_id,
                    sr.start_date,
                    sr.selected_days,
                    sr.service_price,
                    sr.price_unit,
                    sr.status AS request_status,
                    s.name AS subservice_name,
                    s.service_name AS parent_service_name,
                    s.unit AS subservice_unit,
                    sp.unit_price,
                    sp.user_id AS provider_user_id,
                    u_res.user_name AS resident_name,
                    u_res.user_image AS resident_image,
                    da.attendance_id,
                    da.attendance_status,
                    da.provider_confirmed,
                    da.provider_confirmed_at,
                    da.resident_confirmed,
                    da.resident_confirmed_at,
                    da.confirmation_deadline,
                    da.auto_confirmed_at,
                    da.dispute_reason,
                    da.billable_quantity AS saved_qty,
                    da.unit_price AS saved_unit_price,
                    da.payment_id,
                    DATEDIFF(second, SYSUTCDATETIME(), da.confirmation_deadline) AS seconds_remaining,
                    p.status AS payment_status
                FROM ServiceRequests sr
                INNER JOIN ServiceProviders sp ON (sr.provider_id = sp.provider_id OR sr.provider_id = sp.user_id)
                INNER JOIN SubService s ON sr.sub_service_id = s.Id
                INNER JOIN Users u_res ON sr.resident_id = u_res.user_id
                LEFT JOIN DeliveryAttendances da
                    ON da.request_id = sr.request_id
                   AND da.delivery_date = @target_date
                LEFT JOIN Payments p ON da.payment_id = p.payment_id
                WHERE (sp.user_id = @provider_uid OR sr.provider_id = @provider_uid)
                  AND UPPER(sr.status) IN ('ACCEPTED', 'ACTIVE')
                ORDER BY u_res.user_name ASC, s.name ASC
            `);

        const items = [];
        const seenReq = new Set();

        for (const row of srRes.recordset) {
            if (seenReq.has(row.request_id)) continue;
            seenReq.add(row.request_id);

            const hasRecord = Boolean(row.attendance_id);
            if (!hasRecord && !isDateScheduledForRequest(row, targetDate)) {
                continue;
            }

            const pricing = extractDeliveryQuantityAndRate(row, targetDate);
            const status = row.attendance_status || ATTENDANCE_STATUSES.SCHEDULED;
            const formatted = hasRecord
                ? formatAttendanceRow({
                      ...row,
                      delivery_date: targetDate,
                      service_name: row.subservice_name || row.parent_service_name || "Service",
                      billable_quantity: row.saved_qty ?? pricing.quantity,
                      unit_price: row.saved_unit_price ?? pricing.unitPrice,
                  })
                : {
                      attendance_id: null,
                      request_id: row.request_id,
                      resident_id: row.resident_id,
                      provider_user_id: row.provider_user_id,
                      sub_service_id: row.sub_service_id,
                      service_name: row.subservice_name || row.parent_service_name || "Service",
                      delivery_date: targetDate,
                      billable_quantity: pricing.quantity,
                      unit_price: pricing.unitPrice,
                      price_unit: pricing.priceUnit,
                      applicable_charge: 0,
                      projected_charge: Number((pricing.quantity * pricing.unitPrice).toFixed(2)),
                      attendance_status: ATTENDANCE_STATUSES.SCHEDULED,
                      attendance_counted: false,
                      is_billable: false,
                      confirmation_mode: null,
                      provider_confirmed: false,
                      resident_confirmed: null,
                      confirmation_deadline: null,
                      seconds_remaining: null,
                      dispute_reason: null,
                      payment_id: null,
                      payment_status: "Not Billable",
                  };

            items.push({
                ...formatted,
                resident_name: row.resident_name || "Resident",
                resident_image: row.resident_image || null,
                can_mark_complete: status === ATTENDANCE_STATUSES.SCHEDULED,
            });
        }

        return res.status(200).json({
            success: true,
            delivery_date: targetDate,
            items,
        });
    } catch (error) {
        console.error("GET /attendance/provider/:userId error:", error);
        return res.status(500).json({
            success: false,
            message: "Server error fetching provider scheduled attendance.",
            error: error.message,
        });
    }
});

// ============================================================
// 6. GET /api/attendance/calendar?user_id=...&role=RESIDENT|PROVIDER&month=YYYY-MM
// ============================================================
router.get("/calendar", async (req, res) => {
    try {
        const userId = parseInt(req.query.user_id || req.headers["x-user-id"], 10);
        const role = (req.query.role || "RESIDENT").toString();
        const month = (req.query.month || "").toString();

        if (!userId || isNaN(userId)) {
            return res.status(400).json({ success: false, message: "Valid user_id query parameter is required." });
        }

        const pool = await poolPromise;
        const calendar = await buildMonthlyAttendanceCalendar(pool, { userId, role, month });
        return res.status(200).json({
            success: true,
            ...calendar,
        });
    } catch (error) {
        console.error("GET /attendance/calendar error:", error);
        return res.status(500).json({
            success: false,
            message: "Server error loading attendance calendar.",
            error: error.message,
        });
    }
});

module.exports = {
    router,
    buildMonthlyAttendanceCalendar,
};

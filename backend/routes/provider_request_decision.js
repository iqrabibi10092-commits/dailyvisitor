const express = require("express");
const { sql, poolPromise } = require("../db");

const router = express.Router();

// ============================================================
// Helper: Check Request & Provider Ownership
// ============================================================
// Verifies that:
// 1. The service request exists.
// 2. The provider making the decision is the assigned provider.
// 3. The service request is currently in 'Pending' status.
async function verifyRequestAndOwnership(pool, requestId, providerUserId) {
    const result = await pool.request()
        .input("request_id", sql.Int, requestId)
        .query(`
            SELECT
                sr.request_id,
                sr.resident_id,
                sr.provider_id,
                sr.sub_service_id,
                sr.status,
                sr.selected_days,
                s.name AS subservice_name,
                sp.user_id AS provider_user_id,
                u_prov.user_name AS provider_name
            FROM ServiceRequests sr
            INNER JOIN ServiceProviders sp ON sr.provider_id = sp.provider_id
            INNER JOIN SubService s ON sr.sub_service_id = s.Id
            INNER JOIN Users u_prov ON sp.user_id = u_prov.user_id
            WHERE sr.request_id = @request_id
        `);

    if (result.recordset.length === 0) {
        return { error: { status: 404, message: "Service request not found." } };
    }

    const requestRecord = result.recordset[0];

    // Ownership check: must match the assigned provider's user account
    if (providerUserId && parseInt(providerUserId, 10) !== requestRecord.provider_user_id) {
        return { error: { status: 403, message: "You are not authorized to decide on this service request." } };
    }

    // Status check: must currently be Pending
    const currentStatus = (requestRecord.status || "").trim().toLowerCase();
    if (currentStatus !== "pending") {
        return {
            error: {
                status: 400,
                message: `This service request has already been ${currentStatus}. Repeated decisions are not allowed.`
            }
        };
    }

    return { requestRecord };
}

// ============================================================
// PROVIDER DECISION: ACCEPT SERVICE REQUEST
// ============================================================
// URL: POST /api/resident/requests/:requestId/accept
// Calling Screen: provider_notifications.dart (acceptRequest)
// Purpose: Allows the assigned provider to accept a pending service request.
// Updates status to 'Accepted', commits atomically via transaction,
// and sends a 'RequestAccepted' notification to the Resident.
const acceptProviderServiceRequestHandler = async (req, res) => {
    const requestId = parseInt(req.params.requestId, 10);
    const rawProviderUserId = req.body.provider_user_id || req.body.user_id || req.body.provider_id;
    const providerUserId = rawProviderUserId ? parseInt(rawProviderUserId, 10) : null;

    if (!requestId || isNaN(requestId)) {
        return res.status(400).json({
            success: false,
            message: "A valid requestId is required in the URL."
        });
    }

    if (!providerUserId || isNaN(providerUserId)) {
        return res.status(400).json({
            success: false,
            message: "provider_user_id is required in the request body."
        });
    }

    const pool = await poolPromise;

    // Verify request and ownership
    const { error, requestRecord } = await verifyRequestAndOwnership(pool, requestId, providerUserId);
    if (error) {
        return res.status(error.status).json({ success: false, message: error.message });
    }

    // Determine request kind (regular vs extra)
    let isExtra = false;
    try {
        if (requestRecord.selected_days && requestRecord.selected_days.startsWith("{")) {
            const parsed = JSON.parse(requestRecord.selected_days);
            isExtra = parsed.request_kind === "Extra";
        }
    } catch (e) {
        isExtra = false;
    }

    // Execute atomic update and notification in transaction
    const transaction = new sql.Transaction(pool);
    try {
        await transaction.begin();

        // Step 1: Update ServiceRequests status to Accepted ONLY if currently Pending
        const updateRequest = new sql.Request(transaction);
        const updateResult = await updateRequest
            .input("request_id", sql.Int, requestId)
            .query(`
                UPDATE ServiceRequests
                SET status = 'Accepted'
                WHERE request_id = @request_id
                  AND LOWER(status) = 'pending'
            `);

        // Check rowsAffected: if 0, another request already changed the status
        if (!updateResult.rowsAffected || updateResult.rowsAffected[0] === 0) {
            await transaction.rollback();
            return res.status(400).json({
                success: false,
                message: "This service request has already been processed or is no longer pending."
            });
        }

        // Step 2: Create 'RequestAccepted' notification for the Resident (idempotent)
        const notificationTitle = "Service request accepted";
        const notificationMessage = isExtra
            ? `Your extra ${requestRecord.subservice_name} request has been accepted.`
            : `Your ${requestRecord.subservice_name} service is subscribed successfully.`;

        const insertNotification = new sql.Request(transaction);
        await insertNotification
            .input("user_id", sql.Int, requestRecord.resident_id)
            .input("request_id", sql.Int, requestId)
            .input("notification_type", sql.NVarChar(30), "RequestAccepted")
            .input("title", sql.NVarChar(100), notificationTitle)
            .input("message", sql.NVarChar(500), notificationMessage)
            .input("sender_user_id", sql.Int, providerUserId)
            .query(`
                INSERT INTO Notifications
                (
                    user_id,
                    request_id,
                    notification_type,
                    title,
                    message,
                    is_read,
                    created_at,
                    sender_user_id
                )
                SELECT
                    @user_id,
                    @request_id,
                    @notification_type,
                    @title,
                    @message,
                    0,
                    CURRENT_TIMESTAMP,
                    @sender_user_id
                WHERE NOT EXISTS (
                    SELECT 1 FROM Notifications
                    WHERE request_id = @request_id
                      AND notification_type = @notification_type
                )
            `);

        await transaction.commit();


        return res.status(200).json({
            success: true,
            message: "Service request accepted.",
            request_id: requestId,
            status: "Accepted"
        });

    } catch (err) {
        try {
            await transaction.rollback();
        } catch (rbErr) {
            // Ignore rollback errors if already aborted
        }

        console.error("Error accepting service request:", err.message);
        return res.status(500).json({
            success: false,
            message: "Server error while accepting service request.",
            error: err.message
        });
    }
};

// ============================================================
// PROVIDER DECISION: REJECT SERVICE REQUEST
// ============================================================
// URL: POST /api/resident/requests/:requestId/reject
// Calling Screen: provider_notifications.dart (rejectRequest)
// Purpose: Allows the assigned provider to decline a pending service request.
// Updates status to 'Rejected', commits atomically via transaction,
// and sends a 'RequestRejected' notification to the Resident.
const rejectProviderServiceRequestHandler = async (req, res) => {
    const requestId = parseInt(req.params.requestId, 10);
    const rawProviderUserId = req.body.provider_user_id || req.body.user_id || req.body.provider_id;
    const providerUserId = rawProviderUserId ? parseInt(rawProviderUserId, 10) : null;

    if (!requestId || isNaN(requestId)) {
        return res.status(400).json({
            success: false,
            message: "A valid requestId is required in the URL."
        });
    }

    if (!providerUserId || isNaN(providerUserId)) {
        return res.status(400).json({
            success: false,
            message: "provider_user_id is required in the request body."
        });
    }

    const pool = await poolPromise;

    // Verify request and ownership
    const { error, requestRecord } = await verifyRequestAndOwnership(pool, requestId, providerUserId);
    if (error) {
        return res.status(error.status).json({ success: false, message: error.message });
    }

    // Execute atomic update and notification in transaction
    const transaction = new sql.Transaction(pool);
    try {
        await transaction.begin();

        // Step 1: Update ServiceRequests status to Rejected ONLY if currently Pending
        const updateRequest = new sql.Request(transaction);
        const updateResult = await updateRequest
            .input("request_id", sql.Int, requestId)
            .query(`
                UPDATE ServiceRequests
                SET status = 'Rejected'
                WHERE request_id = @request_id
                  AND LOWER(status) = 'pending'
            `);

        // Check rowsAffected: if 0, another request already changed the status
        if (!updateResult.rowsAffected || updateResult.rowsAffected[0] === 0) {
            await transaction.rollback();
            return res.status(400).json({
                success: false,
                message: "This service request has already been processed or is no longer pending."
            });
        }

        // Step 2: Create 'RequestRejected' notification for the Resident (idempotent)
        const notificationTitle = "Service request declined";
        const notificationMessage = `Your request for ${requestRecord.subservice_name} was declined by the provider.`;

        const insertNotification = new sql.Request(transaction);
        await insertNotification
            .input("user_id", sql.Int, requestRecord.resident_id)
            .input("request_id", sql.Int, requestId)
            .input("notification_type", sql.NVarChar(30), "RequestRejected")
            .input("title", sql.NVarChar(100), notificationTitle)
            .input("message", sql.NVarChar(500), notificationMessage)
            .input("sender_user_id", sql.Int, providerUserId)
            .query(`
                INSERT INTO Notifications
                (
                    user_id,
                    request_id,
                    notification_type,
                    title,
                    message,
                    is_read,
                    created_at,
                    sender_user_id
                )
                SELECT
                    @user_id,
                    @request_id,
                    @notification_type,
                    @title,
                    @message,
                    0,
                    CURRENT_TIMESTAMP,
                    @sender_user_id
                WHERE NOT EXISTS (
                    SELECT 1 FROM Notifications
                    WHERE request_id = @request_id
                      AND notification_type = @notification_type
                )
            `);

        await transaction.commit();

        return res.status(200).json({
            success: true,
            message: "Service request declined.",
            request_id: requestId,
            status: "Rejected"
        });

    } catch (err) {
        try {
            await transaction.rollback();
        } catch (rbErr) {
            // Ignore rollback errors
        }

        console.error("Error declining service request:", err.message);
        return res.status(500).json({
            success: false,
            message: "Server error while declining service request.",
            error: err.message
        });
    }
};

// Register routes
router.post("/requests/:requestId/accept", acceptProviderServiceRequestHandler);
router.post("/requests/:requestId/reject", rejectProviderServiceRequestHandler);

router.acceptProviderServiceRequestHandler = acceptProviderServiceRequestHandler;
router.rejectProviderServiceRequestHandler = rejectProviderServiceRequestHandler;

module.exports = router;



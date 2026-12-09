import 'dart:convert';

import 'package:flutter/material.dart';

import '../../services/api_service.dart';
import '../../services/global.dart';
import '../../widgets/profile_avatar.dart';
import '../../widgets/termination_notification_card.dart';

typedef ProviderNotificationsApiGet = Future<dynamic> Function(
  String endpoint, {
  Map<String, String>? queryParameters,
  Map<String, String>? headers,
});

typedef ProviderNotificationsApiPost = Future<dynamic> Function(
  String endpoint, {
  Map<String, dynamic>? body,
  Map<String, String>? headers,
});

class ProviderNotifications extends StatefulWidget {
  final ProviderNotificationsApiGet? apiGet;
  final ProviderNotificationsApiPost? apiPost;

  const ProviderNotifications({super.key, this.apiGet, this.apiPost});

  @override
  State<ProviderNotifications> createState() => _ProviderNotificationsState();
}

class _ProviderNotificationsState extends State<ProviderNotifications> {
  final List<Map<String, dynamic>> notifications = [];
  bool isLoading = true;
  String? errorMessage;
  int? processingRequestId;

  @override
  void initState() {
    super.initState();
    loadNotifications();
  }

  Future<void> loadNotifications() async {
    final userId = currentUser?.userId;
    if (userId == null) {
      if (mounted) {
        setState(() {
          isLoading = false;
          errorMessage = 'Please log in to view notifications.';
        });
      }
      return;
    }
    setState(() {
      isLoading = true;
      errorMessage = null;
    });
    try {
      final getter = widget.apiGet ??
          (endpoint, {headers, queryParameters}) =>
              ApiService.get(endpoint, headers: headers, queryParameters: queryParameters);
      final result = await getter('/api/notifications/$userId');
      final items = result['notifications'];
      if (items is! List) {
        throw Exception('Notifications were not returned by the server.');
      }
      if (!mounted) return;
      setState(() {
        notifications
          ..clear()
          ..addAll(
            items.whereType<Map>().map(
              (item) => Map<String, dynamic>.from(item),
            ),
          );
        isLoading = false;
        errorMessage = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        isLoading = false;
        errorMessage = error.toString().replaceFirst('Exception: ', '');
      });
      _showMessage('Could not load notifications: $error');
    }
  }

  Future<void> acceptRequest(Map<String, dynamic> notification) async {
    final requestId = int.tryParse(notification['request_id']?.toString() ?? '');
    final userId = currentUser?.userId;
    if (requestId == null || userId == null) {
      _showMessage('This service request is invalid.');
      return;
    }
    setState(() => processingRequestId = requestId);
    try {
      final poster = widget.apiPost ??
          (endpoint, {body, headers}) =>
              ApiService.post(endpoint, body: body, headers: headers);
      final result = await poster(
        '/api/resident/requests/$requestId/accept',
        body: {'provider_user_id': userId},
      );
      await markRead(notification);
      if (!mounted) return;
      _showMessage(
        result['message']?.toString() ?? 'Service request accepted.',
      );
      await loadNotifications();
    } catch (error) {
      if (!mounted) return;
      _showMessage('Could not accept request: $error');
    } finally {
      if (mounted) setState(() => processingRequestId = null);
    }
  }

  Future<void> respondToSharedService(
    Map<String, dynamic> notification,
    String action, // 'accept' or 'reject'
  ) async {
    final userId = currentUser?.userId;
    final requestId = int.tryParse(notification['request_id']?.toString() ?? '');
    final serviceDate = notification['service_date']?.toString() ?? notification['proposal_date']?.toString();
    final arrangementId = int.tryParse(notification['related_notification_id']?.toString() ?? '');

    if (userId == null) return;
    setState(() => processingRequestId = requestId ?? arrangementId);

    try {
      final poster = widget.apiPost ??
          (endpoint, {body, headers}) =>
              ApiService.post(endpoint, body: body, headers: headers);
      final result = await poster(
        '/api/friends/respond-service',
        body: {
          'arrangement_id': arrangementId,
          'service_request_id': requestId,
          'service_date': serviceDate,
          'action': action,
        },
        headers: {'x-user-id': userId.toString()},
      );
      if (!mounted) return;
      _showMessage(
        result['message']?.toString() ??
            (action == 'accept'
                ? 'Alternative service accepted.'
                : 'Alternative service declined.'),
      );
      await loadNotifications();
    } catch (error) {
      if (mounted) {
        _showMessage('Could not respond: $error');
      }
    } finally {
      if (mounted) setState(() => processingRequestId = null);
    }
  }

  Future<void> respondToFriendRequest(
    Map<String, dynamic> notification,
    String action, // 'accept' or 'reject'
  ) async {
    final userId = currentUser?.userId;
    final requestId = int.tryParse(notification['request_id']?.toString() ?? '');
    if (userId == null || requestId == null) {
      _showMessage('Unable to identify friend request.');
      return;
    }

    setState(() => processingRequestId = requestId);
    try {
      final poster = widget.apiPost ??
          (endpoint, {body, headers}) =>
              ApiService.post(endpoint, body: body, headers: headers);
      final result = await poster(
        '/api/friends/respond',
        body: {
          'friend_request_id': requestId,
          'action': action,
        },
        headers: {'x-user-id': userId.toString()},
      );
      if (!mounted) return;
      _showMessage(
        result['message']?.toString() ??
            (action == 'accept' ? 'Friend request accepted!' : 'Friend request rejected.'),
      );
      await loadNotifications();
    } catch (error) {
      if (mounted) {
        _showMessage('Could not respond to friend request: $error');
      }
    } finally {
      if (mounted) setState(() => processingRequestId = null);
    }
  }

  Future<void> respondToTerminationRequest(
    Map<String, dynamic> notification,
    String action,
  ) async {
    final userId = currentUser?.userId;
    final terminationId = int.tryParse(
      (notification['termination_id'] ??
              notification['related_notification_id'] ??
              '')
          .toString(),
    );
    if (userId == null || terminationId == null) {
      _showMessage('Unable to identify termination request.');
      return;
    }

    setState(() => processingRequestId = terminationId);
    try {
      final poster = widget.apiPost ??
          (endpoint, {body, headers}) =>
              ApiService.post(endpoint, body: body, headers: headers);
      final result = await poster(
        '/api/subscriptions/termination-requests/$terminationId/respond',
        body: {'user_id': userId, 'action': action},
        headers: {'x-user-id': '$userId'},
      );
      if (!mounted) return;
      _showMessage(
        result['message']?.toString() ??
            (action == 'approve'
                ? 'Termination approved; subscription ended.'
                : 'Termination rejected; subscription resumed.'),
      );
      await loadNotifications();
    } catch (error) {
      if (mounted) {
        _showMessage('Could not respond to termination request: $error');
      }
    } finally {
      if (mounted) setState(() => processingRequestId = null);
    }
  }

  Future<void> rejectRequest(Map<String, dynamic> notification) async {
    final requestId = int.tryParse(notification['request_id']?.toString() ?? '');
    final userId = currentUser?.userId;
    if (requestId == null || userId == null) {
      _showMessage('This service request is invalid.');
      return;
    }
    setState(() => processingRequestId = requestId);
    try {
      final poster = widget.apiPost ??
          (endpoint, {body, headers}) =>
              ApiService.post(endpoint, body: body, headers: headers);
      final result = await poster(
        '/api/resident/requests/$requestId/reject',
        body: {'provider_user_id': userId},
      );
      await markRead(notification);
      if (!mounted) return;
      _showMessage(
        result['message']?.toString() ?? 'Service request declined.',
      );
      await loadNotifications();
    } catch (error) {
      if (!mounted) return;
      _showMessage('Could not decline request: $error');
    } finally {
      if (mounted) setState(() => processingRequestId = null);
    }
  }

  Future<void> markRead(Map<String, dynamic> notification) async {
    if (notification['is_read'] == true || notification['is_read'] == 1) return;
    final notificationId = int.tryParse(
      notification['notification_id']?.toString() ?? '',
    );
    final userId = currentUser?.userId;
    if (notificationId == null || userId == null) return;
    try {
      final poster = widget.apiPost ??
          (endpoint, {body, headers}) =>
              ApiService.post(endpoint, body: body, headers: headers);
      await poster(
        '/api/notifications/$notificationId/read',
        body: {'user_id': userId},
      );
      if (mounted) setState(() => notification['is_read'] = true);
    } catch (error) {
      if (mounted) _showMessage('Could not mark notification as read: $error');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  List<String> _decodeDateList(dynamic value) {
    dynamic decoded = value;
    if (value is String) {
      try {
        decoded = jsonDecode(value);
      } on FormatException {
        return [];
      }
    }
    if (decoded is! List) return [];
    return decoded.map((item) {
      if (item is Map) {
        final date = item['date']?.toString() ?? '';
        final quantity = item['quantity'];
        return quantity == null ? date : '$date (quantity $quantity)';
      }
      return item.toString();
    }).toList();
  }

  Map<String, String?> _parseAlternativeRequestDetails(Map<String, dynamic> notification) {
    String? serviceName = notification['service_name']?.toString();
    String? senderName = notification['sender_name']?.toString() ??
        notification['proposed_provider_name']?.toString() ??
        notification['sender_user_name']?.toString();
    String? requestDate = notification['service_date']?.toString() ??
        notification['proposal_date']?.toString();
    String? quantity = notification['quantity']?.toString();
    String? deliveryDays = notification['delivery_days']?.toString();
    String? deliveryAddress = notification['delivery_address']?.toString();
    String? notes = notification['notes']?.toString() ??
        notification['extra_details']?.toString();

    final msg = notification['message']?.toString() ?? '';

    if (senderName == null || senderName.isEmpty) {
      final senderMatch = RegExp(r'^([^]+?)\s+(?:has\s+)?shared', caseSensitive: false).firstMatch(msg);
      if (senderMatch != null) {
        senderName = senderMatch.group(1)?.trim();
      }
    }

    if (serviceName == null || serviceName.isEmpty) {
      final svMatch = RegExp(r'for\s+([^(\[]+?)(?:\s*\(|\s+with|\s+on|\s*\[|$)', caseSensitive: false).firstMatch(msg);
      if (svMatch != null) {
        serviceName = svMatch.group(1)?.trim();
      }
    }

    if (quantity == null || quantity.isEmpty) {
      final qMatch = RegExp(r'Qty:\s*([^|\]]+)', caseSensitive: false).firstMatch(msg);
      if (qMatch != null) {
        quantity = qMatch.group(1)?.trim();
      } else {
        final parenMatch = RegExp(r'\(([^)]+)\)\s+with', caseSensitive: false).firstMatch(msg);
        if (parenMatch != null) {
          quantity = parenMatch.group(1)?.trim();
        }
      }
    }

    if (requestDate == null || requestDate.isEmpty) {
      final dMatch = RegExp(r'on\s+(\d{4}-\d{2}-\d{2})', caseSensitive: false).firstMatch(msg);
      if (dMatch != null) {
        requestDate = dMatch.group(1)?.trim();
      }
    }

    if (deliveryDays == null || deliveryDays.isEmpty) {
      final daysMatch = RegExp(r'Days:\s*([^|\]]+)', caseSensitive: false).firstMatch(msg);
      if (daysMatch != null) {
        deliveryDays = daysMatch.group(1)?.trim();
      }
    }

    if (deliveryAddress == null || deliveryAddress.isEmpty) {
      final addrMatch = RegExp(r'Addr:\s*([^|\]]+)', caseSensitive: false).firstMatch(msg);
      if (addrMatch != null) {
        deliveryAddress = addrMatch.group(1)?.trim();
      }
    }

    if (notes == null || notes.isEmpty) {
      final notesMatch = RegExp(r'Notes:\s*([^|\]]+)', caseSensitive: false).firstMatch(msg);
      if (notesMatch != null) {
        notes = notesMatch.group(1)?.trim();
      }
    }

    return {
      'sender_name': senderName ?? 'Co-Service Provider',
      'service_name': serviceName ?? 'Alternative Service',
      'request_date': requestDate,
      'quantity': quantity,
      'delivery_days': deliveryDays,
      'delivery_address': deliveryAddress,
      'notes': notes,
    };
  }

  Widget _buildDetailRow({
    required IconData icon,
    required String label,
    required String value,
    Color? iconColor,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: iconColor ?? Colors.blue.shade700),
          const SizedBox(width: 8),
          SizedBox(
            width: 105,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade700,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }

  IconData _getNotificationIcon(String type) {
    switch (type) {
      case 'request':
        return Icons.assignment_turned_in_outlined;
      case 'accepted':
      case 'alternative_accepted':
        return Icons.check_circle;
      case 'rejected':
      case 'extra_cancelled':
      case 'alternative_rejected':
      case 'alternative_cancelled':
      case 'alternative_expired':
        return Icons.cancel;
      case 'alternative_proposed':
        return Icons.swap_horiz_rounded;
      case 'alternative_assigned':
        return Icons.verified_user_outlined;
      case 'friend_request':
        return Icons.person_add_alt_1;
      case 'friend_accepted':
        return Icons.people_alt;
      case 'provider_arrived':
        return Icons.near_me;
      case 'provider_near':
        return Icons.location_on;
      case 'provider_left':
        return Icons.location_off;
      case 'delivery_started':
        return Icons.delivery_dining;
      case 'service_completed':
        return Icons.done_all;
      case 'attendance_confirmed':
        return Icons.verified_rounded;
      case 'attendance_disputed':
        return Icons.report_problem_rounded;
      case 'attendance_auto_confirmed':
        return Icons.autorenew_rounded;
      case 'service_unable':
        return Icons.warning_amber_rounded;
      case 'resident_instruction':
        return Icons.message_outlined;
      case 'termination_requested':
      case 'service_paused':
        return Icons.pause_circle_outline;
      case 'termination_approved':
        return Icons.stop_circle_outlined;
      case 'termination_rejected':
      case 'service_resumed':
        return Icons.play_circle_outline;
      default:
        return Icons.notifications_active;
    }
  }

  Color _getNotificationColor(String type) {
    switch (type) {
      case 'request':
        return Colors.blue.shade700;
      case 'accepted':
      case 'service_completed':
      case 'attendance_confirmed':
      case 'friend_accepted':
      case 'alternative_accepted':
      case 'termination_rejected':
      case 'service_resumed':
        return Colors.green.shade600;
      case 'attendance_auto_confirmed':
        return Colors.teal.shade600;
      case 'rejected':
      case 'attendance_disputed':
      case 'extra_cancelled':
      case 'alternative_rejected':
      case 'alternative_cancelled':
      case 'alternative_expired':
      case 'termination_approved':
        return Colors.red.shade600;
      case 'service_unable':
      case 'termination_requested':
      case 'service_paused':
        return Colors.orange.shade700;
      case 'alternative_proposed':
        return Colors.blue.shade800;
      case 'alternative_assigned':
        return Colors.indigo.shade600;
      case 'friend_request':
        return Colors.blue.shade700;
      case 'provider_arrived':
        return Colors.indigo.shade700;
      case 'provider_near':
        return Colors.deepOrange.shade600;
      case 'provider_left':
        return Colors.blueGrey.shade600;
      case 'delivery_started':
        return Colors.blue.shade700;
      case 'resident_instruction':
        return Colors.teal.shade700;
      default:
        return Colors.blue.shade600;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: const Text('Notifications', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : errorMessage != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.error_outline, size: 56, color: Colors.red.shade400),
                    const SizedBox(height: 12),
                    Text(
                      'Failed to load notifications',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey.shade800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      errorMessage!,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      onPressed: loadNotifications,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('Try Again'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.blue,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : notifications.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.notifications_none, size: 64, color: Colors.grey.shade400),
                  const SizedBox(height: 12),
                  Text(
                    'No notifications yet',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Customer requests and delivery updates will appear here.',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: loadNotifications,
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                itemCount: notifications.length,
                itemBuilder: (context, index) {
                  final notification = notifications[index];
                  final isRead =
                      notification['is_read'] == true ||
                      notification['is_read'] == 1;
                  final type = (notification['type'] ?? '').toString().trim().toLowerCase();
                  final rawType = (notification['notification_type'] ?? '').toString().trim();
                  final title = (notification['title'] ?? '').toString().trim();
                  final message = (notification['message'] ?? '').toString().trim();
                  final serviceName = (notification['service_name'] ?? '').toString().trim();
                  final senderName = (notification['sender_name'] ??
                          notification['sender_user_name'] ??
                          '')
                      .toString()
                      .trim();
                  final senderAvatarUrl = (notification['sender_image'] ??
                          notification['resident_image'] ??
                          notification['provider_image'])
                      ?.toString();
                  final serviceDate = (notification['service_date'] ??
                          notification['proposal_date'] ??
                          '')
                      .toString()
                      .trim();
                  final createdAt = (notification['created_at'] ?? '').toString().trim();

                  final isFriendRequest =
                      type == 'friend_request' || rawType == 'FriendRequest';
                  final isSharedService =
                      type == 'alternative_proposed' ||
                      rawType == 'AlternativeProposed';
                  final isTermination =
                      type == 'termination_requested' ||
                      type == 'termination_approved' ||
                      type == 'termination_rejected' ||
                      rawType == 'TerminationRequested' ||
                      rawType == 'TerminationApproved' ||
                      rawType == 'TerminationRejected';
                  final isPendingRequest =
                      (type == 'request' || rawType == 'RequestPending') &&
                      notification['request_id'] != null &&
                      (notification['request_status']?.toString().toLowerCase() == 'pending');
                  final isExtraRequest =
                      notification['request_kind']?.toString().toLowerCase() == 'extra';
                  final selectedDates = _decodeDateList(
                    notification['selected_dates'],
                  );

                  final iconType = type.isNotEmpty
                      ? type
                      : (isSharedService
                          ? 'alternative_proposed'
                          : isFriendRequest
                              ? 'friend_request'
                              : isPendingRequest
                                  ? 'request'
                                  : '');
                  final icon = _getNotificationIcon(iconType);
                  final iconColor = _getNotificationColor(iconType);
                  final displayMessage = message.isNotEmpty
                      ? message
                      : (serviceName.isNotEmpty
                          ? 'Update regarding $serviceName service.'
                          : 'You have a new service notification.');
                  final altDetails = isSharedService
                      ? _parseAlternativeRequestDetails(notification)
                      : null;

                  return Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: isRead ? Colors.white : const Color(0xFFF0F7FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isRead ? Colors.grey.shade200 : Colors.blue.shade300,
                        width: isRead ? 1.0 : 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.03),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: () => markRead(notification),
                          child: Stack(
                            children: [
                              if (!isRead)
                                Positioned(
                                  left: 0,
                                  top: 0,
                                  bottom: 0,
                                  width: 4,
                                  child: Container(color: Colors.blue.shade700),
                                ),
                              Padding(
                                padding: EdgeInsets.fromLTRB(
                                  isRead ? 14 : 18,
                                  14,
                                  14,
                                  14,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment: CrossAxisAlignment.center,
                                      children: [
                                        (senderAvatarUrl != null &&
                                                ApiService.resolveMediaUrl(senderAvatarUrl) != null)
                                            ? ProfileAvatar(
                                                imageUrl: senderAvatarUrl,
                                                name: senderName,
                                                radius: 17,
                                                backgroundColor:
                                                    iconColor.withValues(alpha: 0.12),
                                                foregroundColor: iconColor,
                                                fallbackIcon: icon,
                                              )
                                            : Container(
                                                padding: const EdgeInsets.all(6),
                                                decoration: BoxDecoration(
                                                  color: iconColor.withValues(alpha: 0.12),
                                                  shape: BoxShape.circle,
                                                ),
                                                child: Icon(icon, color: iconColor, size: 20),
                                              ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            title.isNotEmpty ? title : 'Notification',
                                            style: TextStyle(
                                              fontSize: 15,
                                              fontWeight: isRead ? FontWeight.w600 : FontWeight.bold,
                                              color: isRead ? Colors.black87 : Colors.blue.shade900,
                                            ),
                                          ),
                                        ),
                                        if (!isRead)
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: Colors.blue.shade700,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: const Text(
                                              'NEW',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold,
                                                letterSpacing: 0.5,
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    if (isTermination) ...[
                                      TerminationNotificationBody(
                                        notification: notification,
                                        isBusy: processingRequestId != null,
                                        onRespond: (action) =>
                                            respondToTerminationRequest(
                                          notification,
                                          action,
                                        ),
                                      ),
                                    ] else if (isSharedService && altDetails != null) ...[
                                      Text(
                                        '${altDetails['sender_name'] ?? 'Co-Service Provider'} shared an alternative delivery request with you.',
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.black87,
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(10),
                                          border: Border.all(color: Colors.grey.shade200),
                                        ),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            _buildDetailRow(
                                              icon: Icons.inventory_2_outlined,
                                              label: 'Service:',
                                              value: altDetails['service_name'] ?? 'Alternative Service',
                                              iconColor: Colors.blue.shade700,
                                            ),
                                            if ((altDetails['request_date'] ?? '').isNotEmpty)
                                              _buildDetailRow(
                                                icon: Icons.event_outlined,
                                                label: 'Request Date:',
                                                value: altDetails['request_date']!,
                                                iconColor: Colors.blue.shade700,
                                              ),
                                            if ((altDetails['quantity'] ?? '').isNotEmpty)
                                              _buildDetailRow(
                                                icon: Icons.format_list_numbered,
                                                label: 'Quantity:',
                                                value: altDetails['quantity']!,
                                                iconColor: Colors.orange.shade700,
                                              ),
                                            if ((altDetails['delivery_days'] ?? '').isNotEmpty)
                                              _buildDetailRow(
                                                icon: Icons.calendar_view_week_outlined,
                                                label: 'Delivery Days:',
                                                value: altDetails['delivery_days']!,
                                                iconColor: Colors.purple.shade700,
                                              ),
                                            if ((altDetails['delivery_address'] ?? '').isNotEmpty)
                                              _buildDetailRow(
                                                icon: Icons.location_on_outlined,
                                                label: 'Delivery Address:',
                                                value: altDetails['delivery_address']!,
                                                iconColor: Colors.red.shade700,
                                              ),
                                            if ((altDetails['notes'] ?? '').isNotEmpty)
                                              _buildDetailRow(
                                                icon: Icons.notes_outlined,
                                                label: "Sender's Notes:",
                                                value: altDetails['notes']!,
                                                iconColor: Colors.teal.shade700,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ] else ...[
                                      Text(
                                        displayMessage,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: Colors.black87,
                                        ),
                                      ),
                                      if (serviceName.isNotEmpty || senderName.isNotEmpty || serviceDate.isNotEmpty) ...[
                                        const SizedBox(height: 6),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 4,
                                          crossAxisAlignment: WrapCrossAlignment.center,
                                          children: [
                                            if (serviceName.isNotEmpty)
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: Colors.blue.shade50,
                                                  borderRadius: BorderRadius.circular(4),
                                                  border: Border.all(color: Colors.blue.shade100),
                                                ),
                                                child: Text(
                                                  serviceName,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: Colors.blue.shade800,
                                                  ),
                                                ),
                                              ),
                                            if (senderName.isNotEmpty)
                                              Text(
                                                'From $senderName',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.grey.shade600,
                                                ),
                                              ),
                                            if (serviceDate.isNotEmpty)
                                              Text(
                                                'Date: $serviceDate',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.grey.shade600,
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ],
                                    if (selectedDates.isNotEmpty) ...[
                                      const SizedBox(height: 8),
                                      Text(
                                        'Requested dates: ${selectedDates.join(', ')}',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFF6B4A12),
                                        ),
                                      ),
                                    ],
                                    if (!isSharedService &&
                                        (notification['extra_details']?.toString().trim() ?? '').isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        'Instructions: ${notification['extra_details']}',
                                        style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
                                      ),
                                    ],
                                    const SizedBox(height: 8),
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        if (createdAt.isNotEmpty)
                                          Row(
                                            children: [
                                              Icon(Icons.access_time, size: 13, color: Colors.grey.shade500),
                                              const SizedBox(width: 4),
                                              Text(
                                                createdAt,
                                                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                                              ),
                                            ],
                                          )
                                        else
                                          const SizedBox.shrink(),
                                        if (!isRead)
                                          TextButton(
                                            onPressed: () => markRead(notification),
                                            style: TextButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                              minimumSize: Size.zero,
                                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                            ),
                                            child: const Text('Mark as read', style: TextStyle(fontSize: 12)),
                                          ),
                                      ],
                                    ),
                                    if (isSharedService) ...[
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: OutlinedButton(
                                              onPressed: processingRequestId == null
                                                  ? () => respondToSharedService(notification, 'reject')
                                                  : null,
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: Colors.red,
                                              ),
                                              child: Text(
                                                processingRequestId == (int.tryParse(notification['request_id']?.toString() ?? '') ?? int.tryParse(notification['related_notification_id']?.toString() ?? ''))
                                                    ? 'Processing...'
                                                    : 'Decline',
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: ElevatedButton(
                                              onPressed: processingRequestId == null
                                                  ? () => respondToSharedService(notification, 'accept')
                                                  : null,
                                              style: ElevatedButton.styleFrom(backgroundColor: Colors.blue),
                                              child: Text(
                                                processingRequestId == (int.tryParse(notification['request_id']?.toString() ?? '') ?? int.tryParse(notification['related_notification_id']?.toString() ?? ''))
                                                    ? 'Processing...'
                                                    : 'Accept Service',
                                                style: const TextStyle(color: Colors.white),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    if (isFriendRequest) ...[
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: OutlinedButton(
                                              onPressed: processingRequestId == null
                                                  ? () => respondToFriendRequest(notification, 'reject')
                                                  : null,
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: Colors.red,
                                              ),
                                              child: Text(
                                                processingRequestId == int.tryParse(notification['request_id']?.toString() ?? '')
                                                    ? 'Processing...'
                                                    : 'Reject',
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: ElevatedButton(
                                              onPressed: processingRequestId == null
                                                  ? () => respondToFriendRequest(notification, 'accept')
                                                  : null,
                                              style: ElevatedButton.styleFrom(backgroundColor: Colors.blue),
                                              child: Text(
                                                processingRequestId == int.tryParse(notification['request_id']?.toString() ?? '')
                                                    ? 'Processing...'
                                                    : 'Accept Friend',
                                                style: const TextStyle(color: Colors.white),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                    if (isPendingRequest) ...[
                                      const SizedBox(height: 10),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: OutlinedButton(
                                              onPressed: processingRequestId == null
                                                  ? () => rejectRequest(notification)
                                                  : null,
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: Colors.red,
                                              ),
                                              child: Text(
                                                processingRequestId == int.tryParse(notification['request_id']?.toString() ?? '')
                                                    ? 'Processing...'
                                                    : 'Reject',
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: ElevatedButton(
                                              onPressed: processingRequestId == null
                                                  ? () => acceptRequest(notification)
                                                  : null,
                                              child: Text(
                                                processingRequestId == int.tryParse(notification['request_id']?.toString() ?? '')
                                                    ? 'Processing...'
                                                    : isExtraRequest
                                                    ? 'Accept Extra'
                                                    : 'Accept Request',
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
    );
  }
}

import 'dart:convert';
import 'package:flutter/material.dart';
import '../../services/api_service.dart';
import '../../services/global.dart';

class EditServiceScreen extends StatefulWidget {
  final Map<String, dynamic> service;

  const EditServiceScreen({super.key, required this.service});

  @override
  State<EditServiceScreen> createState() => _EditServiceScreenState();
}

class _EditServiceScreenState extends State<EditServiceScreen> {
  final List<String> weekDays = const [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  final List<String> shiftNames = const ['Morning', 'Afternoon', 'Evening'];

  final Map<String, bool> selectedDays = {};
  final Map<String, Set<String>> selectedShifts = {};
  final Map<String, TextEditingController> quantityControllers = {};
  final TextEditingController notesController = TextEditingController();

  bool isOneTime = false;
  DateTime? oneTimeDate;
  final TextEditingController oneTimeQtyController =
      TextEditingController(text: '1');
  final Set<String> oneTimeShifts = {'Morning'};

  bool isSaving = false;

  @override
  void initState() {
    super.initState();
    _initializeData();
  }

  void _initializeData() {
    final serviceType = (widget.service['service_type'] ?? '').toString().toLowerCase();
    isOneTime = serviceType == 'one-time' || serviceType == 'onetime';

    // Initialize regular weekday maps
    for (final day in weekDays) {
      selectedDays[day] = false;
      selectedShifts[day] = {'Morning'};
      quantityControllers[day] = TextEditingController(text: '1');
    }

    // Parse existing schedule
    final rawSchedule = widget.service['schedule'];
    List scheduleList = [];
    if (rawSchedule is List) {
      scheduleList = rawSchedule;
    } else if (rawSchedule is String) {
      try {
        scheduleList = jsonDecode(rawSchedule);
      } catch (_) {}
    }

    if (isOneTime) {
      // Parse one-time date & shift/quantity
      final sDateStr = widget.service['start_date']?.toString();
      if (sDateStr != null && sDateStr.isNotEmpty) {
        try {
          oneTimeDate = DateTime.parse(sDateStr);
        } catch (_) {}
      }
      if (scheduleList.isNotEmpty) {
        final item = scheduleList[0];
        oneTimeQtyController.text = item['quantity']?.toString() ?? '1';
        final shifts = item['shifts'];
        if (shifts is List && shifts.isNotEmpty) {
          oneTimeShifts.clear();
          for (final s in shifts) {
            if (s is Map && s['title'] != null) {
              oneTimeShifts.add(s['title'].toString());
            } else if (s != null) {
              oneTimeShifts.add(s.toString());
            }
          }
        }
      }
    } else {
      // Preselect the days already saved for that regular service
      for (final item in scheduleList) {
        if (item is Map) {
          final dayTitle = item['day_title']?.toString();
          if (dayTitle != null && weekDays.contains(dayTitle)) {
            selectedDays[dayTitle] = true;
            quantityControllers[dayTitle]?.text =
                item['quantity']?.toString() ?? '1';

            final shifts = item['shifts'];
            if (shifts is List && shifts.isNotEmpty) {
              selectedShifts[dayTitle]?.clear();
              for (final s in shifts) {
                if (s is Map && s['title'] != null) {
                  selectedShifts[dayTitle]?.add(s['title'].toString());
                } else if (s != null) {
                  selectedShifts[dayTitle]?.add(s.toString());
                }
              }
              if (selectedShifts[dayTitle]!.isEmpty) {
                selectedShifts[dayTitle]!.add('Morning');
              }
            }
          }
        }
      }
    }

    // Pre-populate notes/extra instructions
    final notesVal = widget.service['extra_details'];
    if (notesVal != null) {
      notesController.text = notesVal.toString();
    }
  }

  @override
  void dispose() {
    oneTimeQtyController.dispose();
    notesController.dispose();
    for (final c in quantityControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  List<Map<String, dynamic>> _buildSchedule() {
    if (isOneTime) {
      final dayName = oneTimeDate != null
          ? weekDays[oneTimeDate!.weekday - 1]
          : 'Monday';
      return [
        {
          'day_title': dayName,
          'shifts': oneTimeShifts.toList(),
          'quantity': oneTimeQtyController.text.trim(),
        }
      ];
    }

    return weekDays
        .where((day) => selectedDays[day] == true)
        .map(
          (day) => {
            'day_title': day,
            'shifts': selectedShifts[day]!.toList(),
            'quantity': quantityControllers[day]!.text.trim(),
          },
        )
        .toList();
  }

  Future<void> _saveChanges() async {
    final userId = currentUser?.userId;
    final requestId = widget.service['request_id'];
    if (userId == null || requestId == null) return;

    final schedule = _buildSchedule();
    if (!isOneTime && schedule.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select at least one day (Monday to Sunday).'),
        ),
      );
      return;
    }

    for (final day in schedule) {
      final qty = double.tryParse(day['quantity'].toString());
      if (qty == null || qty <= 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Please enter a valid quantity for ${day['day_title']}.'),
          ),
        );
        return;
      }
      final shifts = day['shifts'] as List;
      if (shifts.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Please select at least one shift for ${day['day_title']}.'),
          ),
        );
        return;
      }
    }

    setState(() => isSaving = true);

    try {
      final res = await ApiService.put(
        '/api/resident/requests/$requestId',
        headers: {'x-user-id': userId.toString()},
        body: {
          'resident_id': userId,
          'schedule': schedule,
          'notes': notesController.text.trim(),
          if (isOneTime && oneTimeDate != null)
            'start_date':
                '${oneTimeDate!.year}-${oneTimeDate!.month.toString().padLeft(2, '0')}-${oneTimeDate!.day.toString().padLeft(2, '0')}',
        },
      );

      if (!mounted) return;
      setState(() => isSaving = false);

      if (res['success'] == true) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message'] ?? 'Service schedule updated successfully!'),
            backgroundColor: Colors.green,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['message'] ?? 'Failed to update service schedule.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final serviceName = widget.service['service_name'] ?? 'Service';
    final subserviceName = widget.service['subservice_name'] ?? '';
    final unit = widget.service['unit'] ?? widget.service['price_unit'] ?? 'unit';
    final providerPrice = widget.service['service_price'] ?? widget.service['price'];

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: const Text(
          'Edit Service Schedule',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        backgroundColor: Colors.blue,
        foregroundColor: Colors.white,
        centerTitle: true,
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Service header info (Read-only price & name)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.blue.shade200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$serviceName - $subserviceName',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.lock_outline, size: 16, color: Colors.blueGrey),
                    const SizedBox(width: 4),
                    Text(
                      'Provider Price: Rs. $providerPrice / $unit (Fixed)',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.blueGrey.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  isOneTime
                      ? 'Type: One-Time Service'
                      : 'Type: Regular Recurring Service',
                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // ----------------------------------------------------
          // ONE-TIME SERVICE SCHEDULE EDITING
          // ----------------------------------------------------
          if (isOneTime) ...[
            const Text(
              'Service Date (Preserved)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                border: Border.all(color: Colors.grey.shade400),
                borderRadius: BorderRadius.circular(8),
                color: Colors.grey.shade100,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    oneTimeDate != null
                        ? '${oneTimeDate!.day}/${oneTimeDate!.month}/${oneTimeDate!.year}'
                        : 'Scheduled Date',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const Icon(Icons.event_available, color: Colors.blue),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Select Shift',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: shiftNames.map((shift) {
                final isSel = oneTimeShifts.contains(shift);
                return FilterChip(
                  label: Text(shift),
                  selected: isSel,
                  selectedColor: Colors.blue.shade100,
                  checkmarkColor: Colors.blue,
                  onSelected: (selected) {
                    setState(() {
                      if (selected) {
                        oneTimeShifts.add(shift);
                      } else {
                        if (oneTimeShifts.length > 1) {
                          oneTimeShifts.remove(shift);
                        }
                      }
                    });
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Text(
              'Quantity ($unit)',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: oneTimeQtyController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                suffixText: unit,
                border: const OutlineInputBorder(),
              ),
            ),
          ]

          // ----------------------------------------------------
          // REGULAR SERVICE: MONDAY - SUNDAY WITH CHECKBOXES & SHIFTS
          // ----------------------------------------------------
          else ...[
            const Text(
              'Active Delivery Days (Monday – Sunday)',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            const Text(
              'Check or uncheck individual days. Configure shifts and quantity for each active day.',
              style: TextStyle(fontSize: 13, color: Colors.black54),
            ),
            const SizedBox(height: 12),
            ...weekDays.map(
              (day) => Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: selectedDays[day] == true
                      ? Colors.blue.shade50.withValues(alpha: 0.5)
                      : Colors.grey.shade50,
                  border: Border.all(
                    color: selectedDays[day] == true
                        ? Colors.blue.shade300
                        : Colors.grey.shade200,
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        day,
                        style: TextStyle(
                          fontWeight: selectedDays[day] == true
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: selectedDays[day] == true
                              ? Colors.blue.shade900
                              : Colors.black87,
                        ),
                      ),
                      value: selectedDays[day],
                      onChanged: (value) => setState(() {
                        selectedDays[day] = value ?? false;
                        if (value != true) selectedShifts[day]!.clear();
                        if (value == true && selectedShifts[day]!.isEmpty) {
                          selectedShifts[day]!.add('Morning');
                        }
                      }),
                    ),
                    if (selectedDays[day] == true) ...[
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        children: shiftNames.map((shift) {
                          final isSel = selectedShifts[day]!.contains(shift);
                          return FilterChip(
                         //   dense: true,
                            label: Text(shift),
                            selected: isSel,
                            selectedColor: Colors.blue.shade100,
                            checkmarkColor: Colors.blue,
                            onSelected: (val) {
                              setState(() {
                                if (val) {
                                  selectedShifts[day]!.add(shift);
                                } else {
                                  if (selectedShifts[day]!.length > 1) {
                                    selectedShifts[day]!.remove(shift);
                                  }
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: quantityControllers[day],
                        keyboardType:
                            const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: 'Quantity for $day ($unit)',
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],

          const SizedBox(height: 16),
          const Text(
            'Delivery Instructions / Notes',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: notesController,
            maxLines: 2,
            decoration: const InputDecoration(
              hintText: 'e.g. Leave package by front door',
              border: OutlineInputBorder(),
            ),
          ),

          const SizedBox(height: 24),
          SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed: isSaving ? null : _saveChanges,
              icon: isSaving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2),
                    )
                  : const Icon(Icons.save, color: Colors.white),
              label: Text(
                isSaving ? 'Saving...' : 'Save Schedule Changes',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.blue,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}


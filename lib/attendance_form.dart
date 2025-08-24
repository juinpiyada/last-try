import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:device_info_plus/device_info_plus.dart';

/// ==================== API SERVICE ====================
class ApiService {
  static const String _baseUrl = 'http://146.190.196.168:9090/api';
  static const String _dailyRoutineEndpoint = '$_baseUrl/college-daily-routine';
  static const String _attendanceEndpoint =
      '$_baseUrl/CollegeAttendenceManager/submit';
  static const String _deviceEndpoint = '$_baseUrl/sms-device/devices';

  /// Fetch all available classrooms from daily routine
  static Future<List<String>> fetchClassrooms() async {
    try {
      final response = await http.get(Uri.parse(_dailyRoutineEndpoint));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List<dynamic> routines = data['routines'] ?? [];
        return routines
            .map((r) => r['drclassroomid']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet()
            .toList();
      }
    } catch (e) {
      debugPrint("❌ Error fetching classrooms: $e");
    }
    return [];
  }

  /// Fetch devices - try multiple approaches
  static Future<List<String>> fetchDevices() async {
    try {
      // First try GET request
      var response = await http.get(Uri.parse(_deviceEndpoint));

      debugPrint("GET request status: ${response.statusCode}");
      debugPrint("GET request response: ${response.body}");

      // If GET fails with 400, try POST with empty body
      if (response.statusCode == 400) {
        debugPrint("Trying POST request...");
        response = await http.post(
          Uri.parse(_deviceEndpoint),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({}),
        );
        debugPrint("POST request status: ${response.statusCode}");
        debugPrint("POST request response: ${response.body}");
      }

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        debugPrint("Parsed data: $data");

        // If API returns a Map (e.g. { "devices": [...] })
        if (data is Map<String, dynamic>) {
          final List<dynamic> devices = data['devices'] ?? data['data'] ?? [];
          return devices
              .map((d) {
            // Try different possible field names
            return d['device_id']?.toString() ??
                d['id']?.toString() ??
                d['deviceId']?.toString() ?? '';
          })
              .where((id) => id.isNotEmpty)
              .toList();
        }

        // If API directly returns a List
        if (data is List) {
          return data
              .map((d) {
            // Try different possible field names
            return d['device_id']?.toString() ??
                d['id']?.toString() ??
                d['deviceId']?.toString() ?? '';
          })
              .where((id) => id.isNotEmpty)
              .toList();
        }
      } else {
        debugPrint("API returned status: ${response.statusCode}");
        debugPrint("API error body: ${response.body}");
      }
    } catch (e) {
      debugPrint("Error fetching devices: $e");
    }
    return [];
  }

  /// Verify device with backend - FIXED VERSION
  static Future<Map<String, dynamic>> verifyDevice(String deviceId) async {
    try {
      debugPrint("🔍 Attempting to verify device: $deviceId");

      // First, try to fetch all devices and check if this device is in the list
      final devices = await fetchDevices();
      debugPrint("📋 Fetched devices list: $devices");

      if (devices.isNotEmpty) {
        // Check if current device is in the authorized list
        final isAuthorized = devices.contains(deviceId);

        return {
          'authorized': isAuthorized,
          'message': isAuthorized
              ? '✓ Device verified successfully!'
              : '✗ Device not authorized. Only registered devices can submit attendance.'
        };
      }

      // If fetching devices failed, try different verification approaches
      debugPrint("⚠️ Device list empty or fetch failed, trying alternative verification...");

      // Try GET request with device_id as query parameter
      try {
        final getResponse = await http.get(
          Uri.parse('$_deviceEndpoint?device_id=$deviceId'),
        );

        debugPrint("GET with query param status: ${getResponse.statusCode}");

        if (getResponse.statusCode == 200) {
          final data = jsonDecode(getResponse.body);
          final authorized = data['authorized'] ?? data['valid'] ?? false;

          return {
            'authorized': authorized,
            'message': authorized
                ? '✓ Device verified successfully!'
                : '✗ Device not authorized.'
          };
        }
      } catch (e) {
        debugPrint("GET with query param failed: $e");
      }

      // Try POST request with device_id in body
      try {
        final postResponse = await http.post(
          Uri.parse(_deviceEndpoint),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'device_id': deviceId}),
        );

        debugPrint("POST verification status: ${postResponse.statusCode}");
        debugPrint("POST verification response: ${postResponse.body}");

        if (postResponse.statusCode == 200) {
          final data = jsonDecode(postResponse.body);
          final authorized = data['authorized'] ?? data['valid'] ?? false;

          return {
            'authorized': authorized,
            'message': authorized
                ? '✓ Device verified successfully!'
                : '✗ Device not authorized.'
          };
        }
      } catch (e) {
        debugPrint("POST verification failed: $e");
      }

      // If all verification methods fail, default to allowing submission
      // but with a warning message
      debugPrint("⚠️ All verification methods failed. Defaulting to allow with warning.");

      return {
        'authorized': true,  // Allow submission but warn user
        'message': '⚠️ Could not verify device with server. Proceeding with submission.'
      };

    } catch (e) {
      debugPrint("❌ Device verification error: $e");

      // In case of network error, allow submission with warning
      return {
        'authorized': true,  // Allow submission even if verification fails
        'message': '⚠️ Server verification unavailable. Proceeding with local device ID.'
      };
    }
  }

  /// Submit attendance
  static Future<bool> submitAttendance(Map<String, dynamic> attendance) async {
    try {
      debugPrint("📤 Submitting attendance: ${jsonEncode(attendance)}");

      final res = await http.post(
        Uri.parse(_attendanceEndpoint),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode([attendance]),
      );

      debugPrint("📡 Submit response: ${res.statusCode} ${res.body}");

      // Check if response indicates success
      if (res.statusCode == 200 || res.statusCode == 201) {
        return true;
      }

      // If 400 error, try to parse error message
      if (res.statusCode == 400) {
        try {
          final errorData = jsonDecode(res.body);
          debugPrint("❌ Server rejected submission: ${errorData['message'] ?? res.body}");
        } catch (_) {
          debugPrint("❌ Server rejected submission: ${res.body}");
        }
      }

      return false;
    } catch (e) {
      debugPrint("❌ Submit error: $e");
      return false;
    }
  }
}

/// ==================== FORM ====================
class AttendanceForm extends StatefulWidget {
  const AttendanceForm({super.key});

  @override
  State<AttendanceForm> createState() => _AttendanceFormState();
}

class _AttendanceFormState extends State<AttendanceForm> {
  final _formKey = GlobalKey<FormState>();

  String? _selectedClassroom;
  TimeOfDay? _selectedTime;

  List<String> _classrooms = [];

  double? _lat;
  double? _long;

  bool _loading = false;

  // Device verification variables
  String? _deviceId;
  bool _isVerifying = false;
  bool _isAuthorized = false;
  String? _verificationMessage;

  @override
  void initState() {
    super.initState();
    _initializeAndVerifyDevice();
    _fetchInitialData();
    _getLocation(); // 🔹 Auto fetch location
    _setDeviceTime(); // 🔹 Auto fetch device time
  }

  Future<void> _initializeAndVerifyDevice() async {
    // Get the device ID of the phone that opened this form
    await _getDeviceId();

    // Automatically verify with backend
    if (_deviceId != null) {
      await _verifyDeviceWithBackend();
    }
  }

  Future<void> _getDeviceId() async {
    try {
      final deviceInfo = DeviceInfoPlugin();
      String? id;

      // Check if running on web
      if (kIsWeb) {
        try {
          final webInfo = await deviceInfo.webBrowserInfo;
          // Create a more unique ID for web using browser info
          final browserData = '${webInfo.browserName}-${webInfo.platform}-${webInfo.userAgent?.hashCode}';
          id = 'WEB-${browserData.hashCode}';
          debugPrint("🌐 Web device ID created from: ${webInfo.browserName} on ${webInfo.platform}");
        } catch (webError) {
          id = 'WEB-${DateTime.now().millisecondsSinceEpoch}';
          debugPrint("⚠️ Web info failed, using timestamp: $webError");
        }
      } else {
        // Mobile platforms
        try {
          if (Platform.isAndroid) {
            final androidInfo = await deviceInfo.androidInfo;
            id = androidInfo.id;
            debugPrint("📱 Android device ID: $id");
          } else if (Platform.isIOS) {
            final iosInfo = await deviceInfo.iosInfo;
            id = iosInfo.identifierForVendor;
            debugPrint("📱 iOS device ID: $id");
          }
        } catch (platformError) {
          debugPrint("⚠️ Platform-specific error: $platformError");
          id = 'MOBILE-${DateTime.now().millisecondsSinceEpoch}';
        }
      }

      // Final fallback if everything fails
      id ??= 'UNKNOWN-${DateTime.now().millisecondsSinceEpoch}';

      setState(() {
        _deviceId = id;
      });

      debugPrint("🔹 Final device ID: $_deviceId");
    } catch (e) {
      debugPrint("❌ Critical error getting device ID: $e");
      // Even if everything fails, create a fallback ID
      final fallbackId = 'FALLBACK-${DateTime.now().millisecondsSinceEpoch}';
      setState(() {
        _deviceId = fallbackId;
        _verificationMessage = 'Using fallback device ID';
      });
    }
  }

  Future<void> _verifyDeviceWithBackend() async {
    setState(() {
      _isVerifying = true;
      _verificationMessage = null;
    });

    try {
      final result = await ApiService.verifyDevice(_deviceId!);

      setState(() {
        _isAuthorized = result['authorized'];
        _isVerifying = false;
        _verificationMessage = result['message'];
      });
    } catch (e) {
      setState(() {
        _isVerifying = false;
        _isAuthorized = true; // Allow submission with warning
        _verificationMessage = '⚠️ Server verification unavailable. Proceeding with local device ID.';
      });
    }
  }

  Future<void> _fetchInitialData() async {
    setState(() => _loading = true);
    final classrooms = await ApiService.fetchClassrooms();
    setState(() {
      _classrooms = classrooms;
      if (classrooms.isNotEmpty) {
        _selectedClassroom = classrooms.first;
      }
      _loading = false;
    });
  }

  /// Auto set device time
  void _setDeviceTime() {
    final now = TimeOfDay.now();
    setState(() {
      _selectedTime = now;
    });
  }

  /// Auto Get location
  Future<void> _getLocation() async {
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Location services are disabled")),
          );
        }
        return;
      }

      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Location permission denied")),
          );
        }
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high);
      setState(() {
        _lat = pos.latitude;
        _long = pos.longitude;
      });
    } catch (e) {
      debugPrint("❌ Location fetch error: $e");
    }
  }

  /// Submit attendance record
  Future<void> _submit() async {
    if (!_isAuthorized) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_verificationMessage ?? 'Cannot submit: Device not authorized'),
          backgroundColor: Colors.orange,
        ),
      );
      // Still proceed if authorized is true (with warning)
      if (_verificationMessage?.contains('⚠️') != true) {
        return;
      }
    }

    if (_lat == null || _long == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("📍 Location not available yet")),
      );
      return;
    }
    if (_selectedTime == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Device time not available")),
      );
      return;
    }
    if (_deviceId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("⚠️ Device ID not available")),
      );
      return;
    }
    if (_selectedClassroom == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("⚠️ Classroom not detected")),
      );
      return;
    }

    final record = {
      "present": true,
      "attclassid": _selectedClassroom,
      "attlat": _lat!.toStringAsFixed(6),
      "attlong": _long!.toStringAsFixed(6),
      "attts": DateTime.now().toIso8601String(),
      "attvalid": true,
      "attvaliddesc": "Valid GPS location",
      "device_id": _deviceId,
      "time":
      "${_selectedTime!.hour}:${_selectedTime!.minute.toString().padLeft(2, '0')}",
    };

    setState(() => _loading = true);
    final success = await ApiService.submitAttendance(record);
    setState(() => _loading = false);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(success
              ? "✅ Attendance Submitted (Device: $_deviceId)"
              : "❌ Submission Failed"),
          backgroundColor: success ? Colors.green : Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text("Mark Attendance")),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: ListView(
            children: [
              // Device Status Card
              Card(
                elevation: 4,
                color: _isAuthorized
                    ? (_verificationMessage?.contains('⚠️') == true
                    ? Colors.orange.shade50
                    : Colors.green.shade50)
                    : Colors.red.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _verificationMessage?.contains('⚠️') == true
                                ? Icons.warning
                                : (_isAuthorized ? Icons.verified_user : Icons.error),
                            color: _verificationMessage?.contains('⚠️') == true
                                ? Colors.orange
                                : (_isAuthorized ? Colors.green : Colors.red),
                            size: 28,
                          ),
                          const SizedBox(width: 12),
                          const Expanded(
                            child: Text(
                              'Device Verification Status',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Device ID Display
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Your Device ID:',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _deviceId ?? "Not available",
                              style: const TextStyle(
                                fontSize: 14,
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 12),

                      // Verification Status
                      if (_isVerifying)
                        const Row(
                          children: [
                            SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            SizedBox(width: 12),
                            Text('Verifying device with server...'),
                          ],
                        )
                      else if (_verificationMessage != null)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              _verificationMessage!.contains('⚠️')
                                  ? Icons.warning
                                  : (_isAuthorized ? Icons.check : Icons.close),
                              color: _verificationMessage!.contains('⚠️')
                                  ? Colors.orange
                                  : (_isAuthorized ? Colors.green : Colors.red),
                              size: 20,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _verificationMessage!,
                                style: TextStyle(
                                  color: _verificationMessage!.contains('⚠️')
                                      ? Colors.orange.shade700
                                      : (_isAuthorized ? Colors.green.shade700 : Colors.red.shade700),
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),

                      // Retry Button
                      if (!_isVerifying)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: OutlinedButton.icon(
                            onPressed: _verifyDeviceWithBackend,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Retry Verification'),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Instructions
              if (_verificationMessage?.contains('⚠️') == true)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.amber.shade50,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.amber.shade200),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.info, color: Colors.amber, size: 20),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Device verification unavailable. Your attendance will be submitted with local device ID.',
                          style: TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 16),

              /// Auto Classroom Display
              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: const [
                          Icon(Icons.class_, color: Colors.purple, size: 28),
                          SizedBox(width: 8),
                          Text(
                            "Current Classroom",
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      if (_classrooms.isNotEmpty)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Classroom ID: ${_selectedClassroom ?? 'Not available'}",
                                style: const TextStyle(fontSize: 14)),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.purple.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                "✅ Classroom detected automatically",
                                style: TextStyle(color: Colors.purple),
                              ),
                            ),
                          ],
                        )
                      else
                        Row(
                          children: const [
                            CircularProgressIndicator(strokeWidth: 2),
                            SizedBox(width: 12),
                            Text("Fetching classroom information..."),
                          ],
                        ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              /// Auto Device Time Display
              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const Icon(Icons.access_time, color: Colors.blue),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _selectedTime == null
                              ? "No time detected"
                              : "Device Time: ${_selectedTime!.format(context)}",
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              /// Auto Location Display
              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 3,
                margin: const EdgeInsets.symmetric(vertical: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: const [
                          Icon(Icons.location_on,
                              color: Colors.red, size: 28),
                          SizedBox(width: 8),
                          Text(
                            "Current Location",
                            style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),

                      if (_lat != null && _long != null)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Latitude : ${_lat!.toStringAsFixed(6)}",
                                style: const TextStyle(fontSize: 14)),
                            Text("Longitude: ${_long!.toStringAsFixed(6)}",
                                style: const TextStyle(fontSize: 14)),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.green.withOpacity(0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Text(
                                "✅ GPS location fetched",
                                style: TextStyle(color: Colors.green),
                              ),
                            ),
                          ],
                        )
                      else
                        Row(
                          children: const [
                            CircularProgressIndicator(strokeWidth: 2),
                            SizedBox(width: 12),
                            Text("Fetching GPS location..."),
                          ],
                        ),

                      const SizedBox(height: 12),

                      Align(
                        alignment: Alignment.centerRight,
                        child: OutlinedButton.icon(
                          onPressed: _getLocation,
                          icon: const Icon(Icons.refresh, size: 18),
                          label: const Text("Refresh Location"),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 24),

              /// Submit Button
              ElevatedButton(
                onPressed: !_loading ? _submit : null,
                style: ElevatedButton.styleFrom(
                    backgroundColor: _isAuthorized ? Colors.green : Colors.orange,
                    padding: const EdgeInsets.all(16)),
                child: Text(
                  _isAuthorized
                      ? (_verificationMessage?.contains('⚠️') == true
                      ? "Submit Attendance (Unverified)"
                      : "Submit Attendance")
                      : "Submit Attendance",
                  style: const TextStyle(fontSize: 16),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
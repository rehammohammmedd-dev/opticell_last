import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../app_state.dart';

final ValueNotifier<String> userDisplayNameNotifier = ValueNotifier<String>('');
final ValueNotifier<bool> hasUnreadNotifier = ValueNotifier<bool>(true);

class UserModel {
  final String name;
  final String email;
  final String role;

  const UserModel({
    required this.name,
    required this.email,
    this.role = '',
  });

  String get initials {
    final parts = name.trim().split(' ');
    if (parts.isEmpty || parts[0].isEmpty) return '?';
    return parts[0][0].toUpperCase();
  }
}

enum BatchStatus { normal, warning, critical }

class BatchReport {
  final String id;
  final String title;
  final String dateTime;
  final BatchStatus status;
  final double temperature;
  final double pressure;
  final String description;

  const BatchReport({
    required this.id,
    required this.title,
    required this.dateTime,
    required this.status,
    required this.temperature,
    required this.pressure,
    required this.description,
  });

  /// Creates a copy with an overridden [status] for UI display purposes.
  BatchReport copyWith({BatchStatus? status}) {
    return BatchReport(
      id: id,
      title: title,
      dateTime: dateTime,
      status: status ?? this.status,
      temperature: temperature,
      pressure: pressure,
      description: description,
    );
  }

  factory BatchReport.fromJson(Map<String, dynamic> json) {
    // Extract all sensor fields from API response
    final double temp = (json['temperature'] as num?)?.toDouble() ?? 0.0;
    final double pressure = (json['pressure'] as num?)?.toDouble() ?? 0.0;
    final double humidity = (json['humidity'] as num?)?.toDouble() ?? 0.0;
    final double gasQuality = (json['gasQuality'] as num?)?.toDouble() ?? 0.0;

    // Recalculate display status based on balanced sensor thresholds
    // This UI-side calculation matches the actual sensor data ranges
    BatchStatus status = _calculateDisplayStatus(temp, pressure, humidity, gasQuality);

    final dynamic dateValue = json['timestamp'] ?? json['dateTime'];
    final String dateTime = dateValue?.toString() ?? '';

    return BatchReport(
      id: json['id']?.toString() ?? '',
      title: json['title'] ?? 'Batch ${json['id'] ?? 'Unknown'}',
      dateTime: dateTime,
      status: status,
      temperature: temp,
      pressure: pressure,
      description: json['description'] ?? 'Sensor reading',
    );
  }

  /// Recalculate display status from sensor values using balanced thresholds.
  ///
  /// The raw sensor data from the backend uses the following value ranges:
  ///   - Temperature: ~20–100+ (raw sensor scale, not room temperature)
  ///   - Pressure:    ~40–120+
  ///   - Humidity:     0–100% (0 may mean "not reported")
  ///   - Gas Quality:  0–500+ (0 may mean "not reported")
  ///
  /// A value of exactly 0 for humidity or gasQuality is treated as
  /// "not reported" and is excluded from classification to avoid
  /// false positives.
  ///
  /// Classification rules:
  /// ┌────────────┬──────────────────────┬──────────────────────┬──────────────────────┐
  /// │  Sensor    │  Normal              │  Warning             │  Critical            │
  /// ├────────────┼──────────────────────┼──────────────────────┼──────────────────────┤
  /// │ Temperature│  20 – 50             │  50 – 70 or 10 – 20 │  < 10 or > 70        │
  /// │ Pressure   │  50 – 90             │  90 – 110 or 30 – 50│  < 30 or > 110       │
  /// │ Humidity   │  30 – 70 (if > 0)    │  15 – 85 (if > 0)   │  < 15 or > 85        │
  /// │ Gas Quality│  < 150 (if > 0)      │  150 – 300 (if > 0) │  ≥ 300               │
  /// └────────────┴──────────────────────┴──────────────────────┴──────────────────────┘
  static BatchStatus _calculateDisplayStatus(
    double temperature,
    double pressure,
    double humidity,
    double gasQuality,
  ) {
    // --- Critical checks (dangerous levels) ---
    final bool tempCritical = temperature < 10 || temperature > 70;
    final bool pressureCritical = pressure < 30 || pressure > 110;
    // Only flag humidity/gas if they are actually reported (> 0)
    final bool humidityCritical =
        humidity > 0 && (humidity < 15 || humidity > 85);
    final bool gasCritical = gasQuality > 0 && gasQuality >= 300;

    if (tempCritical || pressureCritical || humidityCritical || gasCritical) {
      return BatchStatus.critical;
    }

    // --- Warning checks (outside normal but not dangerous) ---
    final bool tempWarning = temperature < 20 || temperature > 50;
    final bool pressureWarning = pressure < 50 || pressure > 90;
    final bool humidityWarning =
        humidity > 0 && (humidity < 30 || humidity > 70);
    final bool gasWarning = gasQuality > 0 && gasQuality >= 150;

    if (tempWarning || pressureWarning || humidityWarning || gasWarning) {
      return BatchStatus.warning;
    }

    // All values within normal range
    return BatchStatus.normal;
  }

  String toCsvRow() =>
      '"$id","$title","$dateTime","${_statusLabel(status)}","$temperature","$pressure","$description"';

  static String _statusLabel(BatchStatus s) {
    switch (s) {
      case BatchStatus.normal:
        return 'Normal';
      case BatchStatus.warning:
        return 'Warning';
      case BatchStatus.critical:
        return 'Critical';
    }
  }
}

const List<Map<String, dynamic>> _dummyJson = [
  {
    'id': '1',
    'title': 'Batch 001',
    'dateTime': '2023-11-16 10:25:30',
    'status': 'normal',
    'temperature': 68.0,
    'pressure': 76.0,
    'description': 'All parameters within range',
  },
  {
    'id': '2',
    'title': 'Batch 002',
    'dateTime': '2023-11-16 10:16:30',
    'status': 'warning',
    'temperature': 72.0,
    'pressure': 68.0,
    'description': 'Pressure slightly above threshold',
  },
  {
    'id': '3',
    'title': 'Batch 003',
    'dateTime': '2023-11-16 10:03:30',
    'status': 'critical',
    'temperature': 90.0,
    'pressure': 83.0,
    'description': 'Temperature exceeding limit',
  },
  {
    'id': '4',
    'title': 'Batch 004',
    'dateTime': '2023-11-14 23:45:10',
    'status': 'normal',
    'temperature': 65.0,
    'pressure': 74.0,
    'description': 'Optimal conditions',
  },
  {
    'id': '5',
    'title': 'Batch 005',
    'dateTime': '2023-11-14 22:30:05',
    'status': 'normal',
    'temperature': 67.0,
    'pressure': 75.0,
    'description': 'All parameters within range',
  },
];

List<BatchReport> get dummyReports =>
    _dummyJson.map((e) => BatchReport.fromJson(e)).toList();

class ApiService {
  static Future<List<BatchReport>> fetchReports() async {
    final endpoint = apiEndpointNotifier.value.trim();
    if (endpoint.isEmpty) {
      debugPrint('API endpoint is empty; using local demo reports only.');
      return dummyReports;
    }

    return fetchReportsFromEndpoint(endpoint);
  }

  static Future<List<BatchReport>> fetchReportsFromEndpoint(
    String endpoint,
  ) async {
    final uri = Uri.parse(endpoint);
    final response = await http.get(
      uri,
      headers: {'Accept': 'application/json'},
    );

    if (response.statusCode != 200) {
      throw StateError(
        'Endpoint request failed with status ${response.statusCode}: ${response.body}',
      );
    }

    final decoded = jsonDecode(response.body);
    final records = decoded is List
        ? decoded
        : decoded['data'] ?? decoded['reports'] ?? [];
    if (records is! List) {
      throw StateError('Unexpected report payload structure');
    }

    return records.map((item) {
      if (item is Map<String, dynamic>) {
        return BatchReport.fromJson(item);
      }
      if (item is Map) {
        return BatchReport.fromJson(Map<String, dynamic>.from(item));
      }
      throw StateError('Invalid report item format');
    }).toList();
  }

  /// Connect to a Server-Sent Events (SSE) endpoint and emit report lists
  /// The [endpoint] should point to the normal reports endpoint (e.g. /api/reports).
  /// This method will try to derive a streaming path by appending '/stream'.
  static Stream<List<BatchReport>> streamReports(String endpoint) async* {
    try {
      final uri = Uri.parse(endpoint);
      Uri streamUri;
      if (uri.path.endsWith('/stream')) {
        streamUri = uri;
      } else {
        final newPath = uri.path.endsWith('/')
            ? '${uri.path}stream'
            : '${uri.path}/stream';
        streamUri = uri.replace(path: newPath);
      }

      final client = http.Client();
      final request = http.Request('GET', streamUri);
      request.headers['Accept'] = 'text/event-stream';

      final streamed = await client
          .send(request)
          .timeout(const Duration(seconds: 10));

      final buffer = StringBuffer();

      await for (final chunk in streamed.stream.transform(utf8.decoder)) {
        buffer.write(chunk);

        String content = buffer.toString();
        // SSE events are separated by a blank line
        int idx;
        while ((idx = content.indexOf('\n\n')) != -1) {
          final rawEvent = content.substring(0, idx).trim();
          content = content.substring(idx + 2);

          // Collect data: lines
          final dataLines = rawEvent
              .split('\n')
              .where((l) => l.startsWith('data:'))
              .map((l) => l.substring(5).trim())
              .toList();

          if (dataLines.isNotEmpty) {
            final payload = dataLines.join('\n');
            try {
              final decoded = jsonDecode(payload);

              // Case 1: Backend sent a single report object (change stream event)
              if (decoded is Map<String, dynamic> &&
                  decoded.containsKey('id')) {
                debugPrint('[SSE] Received single report: ${decoded['id']}');
                yield [BatchReport.fromJson(decoded)];
                continue;
              }
              if (decoded is Map &&
                  decoded.containsKey('id')) {
                debugPrint('[SSE] Received single report (raw Map): ${decoded['id']}');
                yield [BatchReport.fromJson(Map<String, dynamic>.from(decoded))];
                continue;
              }

              // Case 2: Backend sent an array of reports (initial snapshot batch)
              final records = decoded is List
                  ? decoded
                  : decoded['data'] ?? decoded['reports'] ?? [];
              if (records is List && records.isNotEmpty) {
                final list = records.map((item) {
                  if (item is Map<String, dynamic>) {
                    return BatchReport.fromJson(item);
                  }
                  if (item is Map) {
                    return BatchReport.fromJson(
                      Map<String, dynamic>.from(item),
                    );
                  }
                  throw StateError('Invalid report item format');
                }).toList();
                debugPrint('[SSE] Received batch of ${list.length} reports');
                yield list;
              }
            } catch (e) {
              debugPrint('[SSE] Parse error: $e for payload: $payload');
            }
          }
        }

        buffer.clear();
        buffer.write(content);
      }

      client.close();
    } catch (e) {
      // If connection fails, yield nothing and allow callers to handle retries
      yield* const Stream<List<BatchReport>>.empty();
    }
  }

  static Future<String> sendHelpChat(String message) async {
    final uri = Uri.parse(kHelpChatEndpoint);
    final response = await http.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'text/plain'},
      body: jsonEncode({'message': message}),
    );

    if (response.statusCode != 200) {
      throw StateError(
        'Chat endpoint request failed with status ${response.statusCode}: ${response.body}',
      );
    }

    return response.body;
  }
}

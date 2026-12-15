import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'app_clock_service.dart';
import 'global.dart';

class ApiException implements Exception {
  final int statusCode;
  final String message;
  final dynamic data;

  ApiException({required this.statusCode, required this.message, this.data});

  @override
  String toString() => message;
}

class ApiService {
  // ============================================
  // BASE URL
  // ============================================

  // Android Emulator
  // static const String baseUrl = "http://localhost:5000";

  // If using a real phone, replace with your PC IP:

  //static const String baseUrl = "http://192.168.1.5:5000";

  //PTCL 3rd
  // static const String baseUrl = "http://192.168.1.43:5000";

  // static const String baseUrl = "http://192.168.1.11:5000";
  //static const String baseUrl = "http://192.168.1.11:5000";

  //static const String baseUrl = "http://192.168.1.9:5000";

  //phone hosptot
  //static const String baseUrl = "http://10.35.90.210:5000";
  // nytal 5hz

  //phone hosptot

  static const String baseUrl = "http://10.58.34.210:5000";
  //static const String baseUrl = "http://10.35.90.210:5000";

  // ============================================
  // GET
  // ============================================

  static Future<dynamic> get(
    String endpoint, {
    Map<String, String>? queryParameters,
    Map<String, String>? headers,
  }) async {
    try {
      Uri url = Uri.parse("$baseUrl$endpoint");

      // Add query parameters
      if (queryParameters != null) {
        url = url.replace(queryParameters: queryParameters);
      }

      final requestHeaders = <String, String>{};
      if (currentUser?.userId != null) {
        requestHeaders['x-user-id'] = currentUser!.userId.toString();
      }
      if (headers != null) {
        requestHeaders.addAll(headers);
      }

      final response = await http
          .get(url, headers: requestHeaders.isNotEmpty ? requestHeaders : null)
          .timeout(const Duration(seconds: 15));

      return _handleResponse(response);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw Exception("GET request failed: $e");
    }
  }

  // ============================================
  // PUT - JSON DATA
  // ============================================

  static Future<dynamic> put(
    String endpoint, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    try {
      final url = Uri.parse("$baseUrl$endpoint");

      final requestHeaders = <String, String>{
        "Content-Type": "application/json",
      };
      if (currentUser?.userId != null) {
        requestHeaders['x-user-id'] = currentUser!.userId.toString();
      }
      if (headers != null) {
        requestHeaders.addAll(headers);
      }

      final response = await http.put(
        url,
        headers: requestHeaders,
        body: jsonEncode(body ?? {}),
      );

      return _handleResponse(response);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw Exception("PUT request failed: $e");
    }
  }

  // ============================================
  // PATCH - JSON DATA
  // ============================================

  static Future<dynamic> patch(
    String endpoint, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    try {
      final url = Uri.parse("$baseUrl$endpoint");

      final requestHeaders = <String, String>{
        "Content-Type": "application/json",
      };
      if (currentUser?.userId != null) {
        requestHeaders['x-user-id'] = currentUser!.userId.toString();
      }
      if (headers != null) {
        requestHeaders.addAll(headers);
      }

      final response = await http.patch(
        url,
        headers: requestHeaders,
        body: jsonEncode(body ?? {}),
      );

      return _handleResponse(response);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw Exception("PATCH request failed: $e");
    }
  }

  // ============================================
  // POST - JSON DATA
  // ============================================

  static Future<dynamic> post(
    String endpoint, {
    Map<String, dynamic>? body,
    Map<String, String>? headers,
  }) async {
    try {
      final url = Uri.parse("$baseUrl$endpoint");

      final requestHeaders = <String, String>{
        "Content-Type": "application/json",
      };
      if (currentUser?.userId != null) {
        requestHeaders['x-user-id'] = currentUser!.userId.toString();
      }
      if (headers != null) {
        requestHeaders.addAll(headers);
      }

      final response = await http
          .post(url, headers: requestHeaders, body: jsonEncode(body ?? {}))
          .timeout(const Duration(seconds: 15));

      return _handleResponse(response);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw Exception("POST request failed: $e");
    }
  }

  static String? resolveMediaUrl(String? rawPath) {
    if (rawPath == null) return null;
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty || trimmed.toLowerCase() == 'null') return null;

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }

    final normalized = trimmed.replaceAll('\\', '/');
    if (normalized.startsWith('/uploads/')) {
      return '$baseUrl$normalized';
    }
    if (normalized.startsWith('uploads/')) {
      return '$baseUrl/$normalized';
    }
    return null;
  }

  // ============================================
  // DELETE
  // ============================================

  static Future<dynamic> delete(
    String endpoint, {
    Map<String, String>? headers,
  }) async {
    try {
      final url = Uri.parse("$baseUrl$endpoint");
      final reqHeaders = <String, String>{"Content-Type": "application/json"};
      if (currentUser?.userId != null) {
        reqHeaders['x-user-id'] = currentUser!.userId.toString();
      }
      if (headers != null) {
        reqHeaders.addAll(headers);
      }

      final response = await http.delete(url, headers: reqHeaders);
      return _handleResponse(response);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw Exception("DELETE request failed: $e");
    }
  }

  // ============================================
  // POST - WITH IMAGE
  // ============================================

  static Future<dynamic> postWithImage(
    String endpoint, {
    Map<String, String>? fields,
    File? image,
    Uint8List? imageBytes,
    String? imageFilename,
    String imageFieldName = "user_image",
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    try {
      final url = Uri.parse("$baseUrl$endpoint");

      var request = http.MultipartRequest("POST", url);

      // Add normal fields
      if (fields != null) {
        request.fields.addAll(fields);
      }

      // Add current user header
      if (currentUser?.userId != null) {
        request.headers['x-user-id'] = currentUser!.userId.toString();
      }
      if (headers != null) {
        request.headers.addAll(headers);
      }

      // Add image from bytes (cross-platform / web-safe) or local file path
      if (imageBytes != null) {
        request.files.add(
          http.MultipartFile.fromBytes(
            imageFieldName,
            imageBytes,
            filename: (imageFilename != null && imageFilename.isNotEmpty)
                ? imageFilename
                : 'profile.jpg',
          ),
        );
      } else if (image != null) {
        request.files.add(
          await http.MultipartFile.fromPath(imageFieldName, image.path),
        );
      }

      // Send request with timeout
      final streamedResponse = await request.send().timeout(timeout);

      // Convert streamed response
      final response = await http.Response.fromStream(streamedResponse);

      return _handleResponse(response);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw Exception("POST image request failed: $e");
    }
  }

  // ============================================
  // COMMON RESPONSE HANDLER
  // ============================================

  static dynamic _handleResponse(http.Response response) {
    AppClockService.instance.syncFromHeaders(response.headers);
    dynamic data;

    try {
      data = jsonDecode(response.body);
    } catch (e) {
      data = response.body;
    }

    if (response.statusCode >= 200 && response.statusCode < 300) {
      return data;
    }

    // API returned an error
    final String message = (data is Map && data.containsKey("message"))
        ? data["message"].toString()
        : "Request failed: ${response.statusCode}";

    throw ApiException(
      statusCode: response.statusCode,
      message: message,
      data: data,
    );
  }
}

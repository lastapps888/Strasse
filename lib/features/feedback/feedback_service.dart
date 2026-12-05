import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:strasse/core/core.dart';

/// Enregistre les retours dans Supabase ; le Worker Strasse reste le secours si PostgREST est indisponible.
class FeedbackService {
  FeedbackService({
    Dio? dio,
    this.baseUrl = AppConfig.strasseServerUrl,
    String userAgent = '',
    String supabaseUrl = AppConfig.defaultSupabaseUrl,
    String supabaseKey = AppConfig.defaultSupabasePublishableKey,
  })  : supabaseUrl = (supabaseUrl.trim().isEmpty ? AppConfig.defaultSupabaseUrl : supabaseUrl.trim()).replaceAll(RegExp(r'/+$'), ''),
        supabaseKey = supabaseKey.trim().isEmpty ? AppConfig.defaultSupabasePublishableKey : supabaseKey.trim(),
        _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
              sendTimeout: const Duration(seconds: 20),
              headers: {'Accept': 'application/json', if (userAgent.isNotEmpty) 'User-Agent': userAgent},
              validateStatus: (_) => true,
            ));

  final Dio _dio;
  final String baseUrl;
  final String supabaseUrl;
  final String supabaseKey;

  static const int minLength = 10;
  static const int maxLength = 4000;

  static bool responseAccepted(int? status, Object? data) =>
      status != null && status >= 200 && status < 300 && data is Map && data['success'] == true;

  static String subject(DateTime now) {
    String two(int value) => value.toString().padLeft(2, '0');
    return 'Feedback ' + two(now.day) + '/' + two(now.month) + '/' + now.year.toString();
  }

  static String? validate(String text) {
    final value = text.trim();
    if (value.length < minLength) return 'Écrivez au moins ' + minLength.toString() + ' caractères.';
    if (value.length > maxLength) return 'Le message est trop long (maximum ' + maxLength.toString() + ' caractères).';
    return null;
  }

  static String technicalInfo() => 'Strasse ' + AppConfig.version + ' · ' + defaultTargetPlatform.name;

  static String body(String text, {String? technical}) =>
      technical == null ? text.trim() : text.trim() + '\n\n---\n' + technical;

  Future<void> send(String text, {String? technical, String? replyTo}) async {
    final problem = validate(text);
    if (problem != null) throw Failure(FailureKind.client, problem, code: 'invalid_feedback');

    final trimmedReply = replyTo?.trim() ?? '';
    final message = body(text, technical: technical);
    final createdAt = DateTime.now().toUtc().toIso8601String();
    Object? supabaseFailure;

    try {
      final response = await _dio.post<Object?>(
        '$supabaseUrl/rest/v1/feedback',
        data: {
          'message': message,
          if (trimmedReply.isNotEmpty) 'reply_to': trimmedReply,
          'app_version': AppConfig.version,
          'created_at': createdAt,
        },
        options: Options(
          contentType: Headers.jsonContentType,
          headers: {'apikey': supabaseKey, 'Prefer': 'return=minimal'},
        ),
      );
      if (response.statusCode != null && response.statusCode! >= 200 && response.statusCode! < 300) return;
      final data = response.data;
      final reason = data is Map ? (data['message'] ?? data['msg'] ?? data['error'])?.toString() : null;
      supabaseFailure = Failure(
        FailureKind.server,
        reason?.isNotEmpty == true ? reason! : 'Supabase a refusé le retour (HTTP ${response.statusCode ?? 0}).',
        code: 'supabase_feedback_rejected',
      );
    } on DioException catch (error) {
      supabaseFailure = Failure.fromDio(error);
    } catch (error) {
      supabaseFailure = error;
    }

    final endpoint = baseUrl.replaceFirst(RegExp(r'/+$'), '') + '/v1/feedback';
    try {
      final response = await _dio.post<Object>(
        endpoint,
        data: {'message': message, if (trimmedReply.isNotEmpty) 'replyTo': trimmedReply},
        options: Options(contentType: Headers.jsonContentType),
      );
      if (responseAccepted(response.statusCode, response.data)) return;
      final data = response.data;
      final reason = data is Map
          ? data['error'] is Map
              ? (data['error'] as Map)['message']?.toString()
              : data['message']?.toString()
          : null;
      throw Failure(
        FailureKind.server,
        reason?.isNotEmpty == true
            ? reason!
            : 'Supabase et le serveur de secours n’ont pas accepté le retour (HTTP ${response.statusCode ?? 0}).',
        code: 'feedback_rejected',
      );
    } on DioException catch (error) {
      throw Failure(
        FailureKind.server,
        'Enregistrement Supabase impossible (${toFailure(supabaseFailure).message}). Le serveur de secours est également injoignable : ${Failure.fromDio(error).message}',
        code: 'feedback_unavailable',
      );
    }
  }
}

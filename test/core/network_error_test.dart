import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ourgarage/core/network_error.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('recognises the ways a request fails to reach the server', () {
    expect(isNetworkError(const SocketException('Failed host lookup')), isTrue);
    expect(isNetworkError(http.ClientException('Connection reset')), isTrue);
    expect(isNetworkError(TimeoutException('slow')), isTrue);
    expect(isNetworkError(AuthRetryableFetchException()), isTrue);
  });

  test('a 5xx from auth reached the server, so it is not offline', () {
    expect(
      isNetworkError(
        AuthRetryableFetchException(message: 'bad gateway', statusCode: '502'),
      ),
      isFalse,
    );
  });

  test('a server that answered is not offline', () {
    expect(
      isNetworkError(
        const PostgrestException(message: 'invite not found', code: 'P0002'),
      ),
      isFalse,
    );
    expect(isNetworkError(const AuthException('Invalid token')), isFalse);
    expect(isNetworkError(StateError('boom')), isFalse);
  });
}

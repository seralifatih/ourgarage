import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthRetryableFetchException;

/// What to tell someone whose request never reached the server.
const String offlineMessage =
    "You're offline. Check your connection and try again.";

/// Whether [error] means the device couldn't reach the server at all:
/// airplane mode, no signal, DNS failure, a dropped connection or a timeout.
///
/// Supabase lets these through as they come from the HTTP stack rather than
/// wrapping them: database calls throw `http.ClientException` (which on iOS
/// and Android wraps a [SocketException]), and auth calls throw
/// [AuthRetryableFetchException]. A server that answered with an error is not
/// a network error, so the caller can still show what the server said. That
/// includes gotrue's [AuthRetryableFetchException] for a 5xx response, which
/// carries a status code: the device reached the server, it just failed.
bool isNetworkError(Object error) {
  return error is SocketException ||
      error is HttpException ||
      error is TimeoutException ||
      error is http.ClientException ||
      (error is AuthRetryableFetchException && error.statusCode == null);
}

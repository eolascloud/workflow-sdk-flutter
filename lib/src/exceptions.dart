/// Something went wrong between your app and Eolas Cloud.
class EolasException implements Exception {
  /// Creates an exception.
  const EolasException(this.message, {this.httpStatus});

  /// What went wrong.
  final String message;

  /// The HTTP status Eolas Cloud refused with, when it is known: 401 (wrong secret or an expired
  /// token), 403 (address not allowed, or a used token), 404 (unknown URL), 402 (out of credits)
  /// or 429 (too many requests). Browsers don't tell it for connections.
  final int? httpStatus;

  @override
  String toString() =>
      'EolasException: $message${httpStatus == null ? '' : ' (HTTP $httpStatus)'}';
}

/// The connection ended while a run was being followed. The run itself continues in Eolas Cloud.
class EolasConnectionLost extends EolasException {
  /// Creates an exception.
  const EolasConnectionLost(
      [super.message = 'The connection to Eolas Cloud was lost.']);
}

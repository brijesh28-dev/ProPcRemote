sealed class RemoteFailure {
  final String wireCode;
  final String userMessage;

  const RemoteFailure(this.wireCode, this.userMessage);
}

final class SafeModeBlockedFailure extends RemoteFailure {
  const SafeModeBlockedFailure() : super('BLOCKED:SAFE_MODE', 'Action blocked by PC Safe Mode');
}

final class PolicyBlockedFailure extends RemoteFailure {
  const PolicyBlockedFailure(super.wireCode, super.userMessage);
}

final class RemoteCommandError extends RemoteFailure {
  const RemoteCommandError(super.wireCode, super.userMessage);
}

final class TimeoutFailure extends RemoteFailure {
  const TimeoutFailure() : super('TIMEOUT', 'PC request timed out');
}

final class DisconnectedFailure extends RemoteFailure {
  const DisconnectedFailure() : super('DISCONNECTED', 'Not connected to PC');
}

final class IoFailure extends RemoteFailure {
  const IoFailure(String detail) : super('IO_ERROR', detail);
}

sealed class RemoteResult<T> {
  const RemoteResult();

  bool get isSuccess => this is RemoteSuccess<T>;

  RemoteFailure? get failureOrNull =>
      this is RemoteFailureResult<T> ? (this as RemoteFailureResult<T>).failure : null;

  static RemoteResult<String> fromWireResponse(String? rsp) {
    if (rsp == null) {
      return const RemoteFailureResult<String>(TimeoutFailure());
    }
    if (rsp == 'BLOCKED:SAFE_MODE') {
      return const RemoteFailureResult<String>(SafeModeBlockedFailure());
    }
    if (rsp.startsWith('BLOCKED:')) {
      return RemoteFailureResult<String>(
        PolicyBlockedFailure(rsp, 'Action blocked by PC policy (${rsp.substring(8)})'),
      );
    }
    if (rsp.startsWith('ERROR:')) {
      return RemoteFailureResult<String>(
        RemoteCommandError(rsp, 'PC error: ${rsp.substring(6)}'),
      );
    }
    return RemoteSuccess<String>(rsp);
  }
}

final class RemoteSuccess<T> extends RemoteResult<T> {
  final T value;
  const RemoteSuccess(this.value);
}

final class RemoteFailureResult<T> extends RemoteResult<T> {
  final RemoteFailure failure;
  const RemoteFailureResult(this.failure);
}

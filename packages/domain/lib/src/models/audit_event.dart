/// Audit event vocabulary used by both apps and mirrored by SQL constraints.
library;

class AuditActions {
  static const enrollmentCreated = 'enrollment.created';
  static const enrollmentRedeemed = 'enrollment.redeemed';
  static const enrollmentRejected = 'enrollment.rejected';
  static const requestCreated = 'request.created';
  static const requestDelivered = 'request.delivered';
  static const requestAccepted = 'request.accepted';
  static const requestRejected = 'request.rejected';
  static const requestExpired = 'request.expired';
  static const requestCompleted = 'request.completed';
  static const requestFailed = 'request.failed';
  static const deviceRevoked = 'device.revoked';
  static const deviceHeartbeat = 'device.heartbeat';
  static const fileShared = 'file.shared';
  static const fileDownloaded = 'file.downloaded';
  static const supportSessionStarted = 'support.session_started';
  static const supportSessionStopped = 'support.session_stopped';
  static const accessDenied = 'access.denied';
}

class AuditOutcomes {
  static const success = 'success';
  static const denied = 'denied';
  static const error = 'error';
}

/// Configuration handed to `Loop.configure`.
class LoopConfig {
  /// Base URL of the Ingest Worker (https required — see L16).
  /// Default: `https://loop-ingest.loop-push.workers.dev`.
  final String apiBase;

  /// Tenant identifier from the Loop dashboard.
  final String tenantId;

  /// Publishable write-key (`lpk_live_…`). Sent as `Authorization: Bearer …`.
  /// Optional for back-compat with pre-key tenants.
  final String? publishableKey;

  /// iOS App Group id shared with the NotificationServiceExtension.
  /// Silently ignored on Android. Kept so one call site works on both OSes.
  final String? appGroup;

  const LoopConfig({
    required this.apiBase,
    required this.tenantId,
    this.publishableKey,
    this.appGroup,
  });
}

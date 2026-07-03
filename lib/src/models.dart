import 'dart:math';
import 'sdk_info.dart';

// ---------------------------------------------------------------------------
// Trace (W3C traceparent, R3)
// ---------------------------------------------------------------------------

/// W3C trace-context and UUID helpers.
abstract final class Trace {
  static final Random _rng = Random.secure();

  /// Generate `n` random bytes as a lowercase hex string.
  static String randomHex(int bytes) {
    final buf = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buf.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  /// `00-<16 bytes hex>-<8 bytes hex>-01`
  static String newTraceparent() => '00-${randomHex(16)}-${randomHex(8)}-01';

  /// RFC 4122 UUID v4, lowercase, using `Random.secure()`.
  /// Format: `xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx`
  static String newUuid() {
    // 16 random bytes → 32 hex chars.
    final h = randomHex(16);
    // version nibble: position 12 → '4'.
    // variant nibble: position 16 → force 10xx (8–b).
    final v = ((int.parse(h[16], radix: 16) & 0x3) | 0x8).toRadixString(16);
    return '${h.substring(0, 8)}-'
        '${h.substring(8, 12)}-'
        '4${h.substring(13, 16)}-'
        '$v${h.substring(17, 20)}-'
        '${h.substring(20, 32)}';
  }
}

// ---------------------------------------------------------------------------
// EventContext
// ---------------------------------------------------------------------------

/// SDK/app context attached to every event. Optional fields are omitted when
/// unknown — never serialised as `null` (parity with iOS `encodeIfPresent`).
class EventContext {
  final String sdk;
  final String? sdkVersion;
  final String? os;
  final String? osVersion;
  final String? appVersion;
  final String? environment;
  final String? installSource;
  final String? tzIana;
  final String? locale;

  const EventContext({
    this.sdk = loopSdkName,
    this.sdkVersion = loopSdkVersion,
    this.os,
    this.osVersion,
    this.appVersion,
    this.environment,
    this.installSource,
    this.tzIana,
    this.locale,
  });

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{'sdk': sdk};
    if (sdkVersion != null) m['sdkVersion'] = sdkVersion;
    if (os != null) m['os'] = os;
    if (osVersion != null) m['osVersion'] = osVersion;
    if (appVersion != null) m['appVersion'] = appVersion;
    if (environment != null) m['environment'] = environment;
    if (installSource != null) m['installSource'] = installSource;
    if (tzIana != null) m['tzIana'] = tzIana;
    if (locale != null) m['locale'] = locale;
    return m;
  }
}

// ---------------------------------------------------------------------------
// LoopValue
// ---------------------------------------------------------------------------

/// Typed property value (mirrors iOS `LoopValue`).
/// Accepted Dart types: `String`, `int`, `double`, `bool`, `List<Object?>`.
/// The backend coerces against the declared catalogue type (R6) — we never
/// coerce client-side. Unknown types are dropped with a debug log.
sealed class LoopValue {
  const LoopValue();

  Object toJson() {
    return switch (this) {
      LoopString(:final value) => value,
      LoopInt(:final value) => value,
      LoopDouble(:final value) => value,
      LoopBool(:final value) => value,
      LoopArray(:final value) => value.map((e) => e.toJson()).toList(),
    };
  }
}

class LoopString extends LoopValue {
  final String value;
  const LoopString(this.value);
}

class LoopInt extends LoopValue {
  final int value;
  const LoopInt(this.value);
}

class LoopDouble extends LoopValue {
  final double value;
  const LoopDouble(this.value);
}

class LoopBool extends LoopValue {
  final bool value;
  const LoopBool(this.value);
}

class LoopArray extends LoopValue {
  final List<LoopValue> value;
  const LoopArray(this.value);
}

/// Convert a plain Dart `Object?` to `LoopValue`. Unsupported types return null
/// and are logged in debug mode.
LoopValue? loopValueOf(Object? v, {String? debugKey}) {
  if (v is String) return LoopString(v);
  if (v is int) return LoopInt(v);
  if (v is double) return LoopDouble(v);
  if (v is bool) return LoopBool(v);
  if (v is List) {
    final children = v.map((e) => loopValueOf(e)).whereType<LoopValue>().toList();
    return LoopArray(children);
  }
  return null;
}

// ---------------------------------------------------------------------------
// EventEnvelope
// ---------------------------------------------------------------------------

/// The canonical event envelope — exact shape the Ingest Worker validates.
class EventEnvelope {
  final String eventId;
  final String tenantId;
  final String externalId;
  final String name;
  final Map<String, LoopValue> properties;
  final int occurredAt;
  final EventContext context;
  final String traceparent;
  final String? tracestate;

  EventEnvelope({
    required this.tenantId,
    required this.externalId,
    required this.name,
    Map<String, LoopValue>? properties,
    int? occurredAt,
    required this.context,
    String? eventId,
    String? traceparent,
    this.tracestate,
  })  : eventId = eventId ?? _newEventId(),
        properties = properties ?? const {},
        occurredAt = occurredAt ?? DateTime.now().millisecondsSinceEpoch,
        traceparent = traceparent ?? Trace.newTraceparent();

  static String _newEventId() => Trace.newUuid();

  Map<String, dynamic> toJson() {
    final props = <String, dynamic>{};
    for (final entry in properties.entries) {
      props[entry.key] = entry.value.toJson();
    }
    final m = <String, dynamic>{
      'eventId': eventId,
      'tenantId': tenantId,
      'externalId': externalId,
      'name': name,
      'properties': props,
      'occurredAt': occurredAt,
      'context': context.toJson(),
      'traceparent': traceparent,
    };
    if (tracestate != null) m['tracestate'] = tracestate;
    return m;
  }
}

/// Exact, fail-closed IEEE-754 floating-point to fixed-width integer conversions.
///
/// Swift's unchecked integer initializers (`Int64(x)`, `UInt64(x)`, `Int32(x)`, etc.) trap at runtime
/// on `NaN`, `±∞`, or out-of-range inputs—including subtle IEEE-754 rounding-up boundaries such as
/// `Double(Int64.max) == 9_223_372_036_854_775_808.0` (`2^63`), which rounds *up* above `Int64.max`
/// and traps even when a naive guard checks `x <= Double(Int64.max)`.
///
/// Every helper here validates finiteness and exact power-of-two exclusive upper bounds (`lo <= x < hi`)
/// before truncating toward zero, returning `nil` on any invalid or out-of-range value.
public enum CheckedFloatCast {
  // MARK: - Double -> Signed / Unsigned Integers

  /// Converts `value` to `Int64` iff finite and strictly within `[-2^63, 2^63)` (`-0x1p63 <= x < 0x1p63`).
  @inlinable
  public static func toInt64(_ value: Double) -> Int64? {
    guard value.isFinite, value >= -0x1p63, value < 0x1p63 else { return nil }
    return Int64(value)
  }

  /// Converts `value` to `Int` iff finite and representable without trapping.
  @inlinable
  public static func toInt(_ value: Double) -> Int? {
    #if arch(i386) || arch(arm) || arch(arm64_32) || arch(wasm32)
      toInt32(value).map(Int.init)
    #else
      toInt64(value).map(Int.init)
    #endif
  }

  /// Converts `value` to `UInt64` iff finite and strictly within `[0, 2^64)` (`0 <= x < 0x1p64`).
  @inlinable
  public static func toUInt64(_ value: Double) -> UInt64? {
    guard value.isFinite, value >= 0.0, value < 0x1p64 else { return nil }
    return UInt64(value)
  }

  /// Converts `value` to `UInt` iff finite and representable without trapping.
  @inlinable
  public static func toUInt(_ value: Double) -> UInt? {
    #if arch(i386) || arch(arm) || arch(arm64_32) || arch(wasm32)
      toUInt32(value).map(UInt.init)
    #else
      toUInt64(value).map(UInt.init)
    #endif
  }

  /// Converts `value` to `Int32` iff finite and strictly within `[-2^31, 2^31)` (`-0x1p31 <= x < 0x1p31`).
  @inlinable
  public static func toInt32(_ value: Double) -> Int32? {
    guard value.isFinite, value >= -0x1p31, value < 0x1p31 else { return nil }
    return Int32(value)
  }

  /// Converts `value` to `UInt32` iff finite and strictly within `[0, 2^32)` (`0 <= x < 0x1p32`).
  @inlinable
  public static func toUInt32(_ value: Double) -> UInt32? {
    guard value.isFinite, value >= 0.0, value < 0x1p32 else { return nil }
    return UInt32(value)
  }

  /// Converts `value` to `Int16` iff finite and strictly within `[-32768, 32768)`.
  @inlinable
  public static func toInt16(_ value: Double) -> Int16? {
    guard value.isFinite, value >= -32_768.0, value < 32_768.0 else { return nil }
    return Int16(value)
  }

  /// Converts `value` to `UInt16` iff finite and strictly within `[0, 65536)`.
  @inlinable
  public static func toUInt16(_ value: Double) -> UInt16? {
    guard value.isFinite, value >= 0.0, value < 65_536.0 else { return nil }
    return UInt16(value)
  }

  /// Converts `value` to `Int8` iff finite and strictly within `[-128, 128)`.
  @inlinable
  public static func toInt8(_ value: Double) -> Int8? {
    guard value.isFinite, value >= -128.0, value < 128.0 else { return nil }
    return Int8(value)
  }

  /// Converts `value` to `UInt8` iff finite and strictly within `[0, 256)`.
  @inlinable
  public static func toUInt8(_ value: Double) -> UInt8? {
    guard value.isFinite, value >= 0.0, value < 256.0 else { return nil }
    return UInt8(value)
  }

  // MARK: - Float -> Signed / Unsigned Integers

  /// Converts `value` to `Int64` iff finite and strictly within `[-2^63, 2^63)` in `Float`.
  @inlinable
  public static func toInt64(_ value: Float) -> Int64? {
    guard value.isFinite, value >= -0x1p63, value < 0x1p63 else { return nil }
    return Int64(value)
  }

  /// Converts `value` to `Int` iff finite and representable without trapping.
  @inlinable
  public static func toInt(_ value: Float) -> Int? {
    #if arch(i386) || arch(arm) || arch(arm64_32) || arch(wasm32)
      toInt32(value).map(Int.init)
    #else
      toInt64(value).map(Int.init)
    #endif
  }

  /// Converts `value` to `UInt64` iff finite and strictly within `[0, 2^64)` in `Float`.
  @inlinable
  public static func toUInt64(_ value: Float) -> UInt64? {
    guard value.isFinite, value >= 0.0, value < 0x1p64 else { return nil }
    return UInt64(value)
  }

  /// Converts `value` to `Int32` iff finite and strictly within `[-2^31, 2^31)` in `Float`.
  @inlinable
  public static func toInt32(_ value: Float) -> Int32? {
    guard value.isFinite, value >= -0x1p31, value < 0x1p31 else { return nil }
    return Int32(value)
  }

  /// Converts `value` to `UInt32` iff finite and strictly within `[0, 2^32)` in `Float`.
  @inlinable
  public static func toUInt32(_ value: Float) -> UInt32? {
    guard value.isFinite, value >= 0.0, value < 0x1p32 else { return nil }
    return UInt32(value)
  }

  /// Converts `value` to `Int16` iff finite and strictly within `[-32768, 32768)` in `Float`.
  @inlinable
  public static func toInt16(_ value: Float) -> Int16? {
    guard value.isFinite, value >= -32_768.0, value < 32_768.0 else { return nil }
    return Int16(value)
  }

  /// Converts `value` to `UInt16` iff finite and strictly within `[0, 65536)` in `Float`.
  @inlinable
  public static func toUInt16(_ value: Float) -> UInt16? {
    guard value.isFinite, value >= 0.0, value < 65_536.0 else { return nil }
    return UInt16(value)
  }

  /// Converts `value` to `Int8` iff finite and strictly within `[-128, 128)` in `Float`.
  @inlinable
  public static func toInt8(_ value: Float) -> Int8? {
    guard value.isFinite, value >= -128.0, value < 128.0 else { return nil }
    return Int8(value)
  }

  /// Converts `value` to `UInt8` iff finite and strictly within `[0, 256)` in `Float`.
  @inlinable
  public static func toUInt8(_ value: Float) -> UInt8? {
    guard value.isFinite, value >= 0.0, value < 256.0 else { return nil }
    return UInt8(value)
  }
}

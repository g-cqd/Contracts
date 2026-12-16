public import Foundation

#if canImport(CoreGraphics)
  public import CoreFoundation
#endif

/// Opt-in compile-time marker protocol for immutable, value-semantic types safe to wrap in
/// ``Refined`` and ``CheckedRefined`` with zero runtime reflection overhead (~1 ns at `-O`).
///
/// Standard library primitives, immutable Foundation / CoreGraphics value types, and generic
/// value containers (`Optional`, `Array`, `Set`, `Dictionary`, `Range`, `ClosedRange`, `Result`,
/// `Refined`, `CheckedRefined`) conform automatically via conditional conformances.
///
/// User-defined structs containing only value-semantic properties (e.g., `String`, `Int`, `[String]`)
/// can conform to `ValueSemantic` to bypass runtime `Mirror` inspection at zero cost.
/// Never conform a reference type (`class`), closure wrapper, or pointer/aliasing wrapper.
public protocol ValueSemantic: Sendable {}

// MARK: - Swift Standard Library Value Types

extension Bool: ValueSemantic {}
extension Int: ValueSemantic {}
extension Int8: ValueSemantic {}
extension Int16: ValueSemantic {}
extension Int32: ValueSemantic {}
extension Int64: ValueSemantic {}
extension UInt: ValueSemantic {}
extension UInt8: ValueSemantic {}
extension UInt16: ValueSemantic {}
extension UInt32: ValueSemantic {}
extension UInt64: ValueSemantic {}
@available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
extension Int128: ValueSemantic {}
@available(macOS 15.0, iOS 18.0, tvOS 18.0, watchOS 11.0, visionOS 2.0, *)
extension UInt128: ValueSemantic {}
extension Float: ValueSemantic {}
extension Double: ValueSemantic {}
#if arch(arm64) || !os(macOS)
  @available(macOS 11.0, iOS 14.0, tvOS 14.0, watchOS 7.0, *)
  extension Float16: ValueSemantic {}
#endif
extension String: ValueSemantic {}
extension Substring: ValueSemantic {}
extension Character: ValueSemantic {}
extension Unicode.Scalar: ValueSemantic {}
extension StaticString: ValueSemantic {}
extension Duration: ValueSemantic {}
extension Never: ValueSemantic {}

// MARK: - Conditional Generic Container Conformances

extension Optional: ValueSemantic where Wrapped: ValueSemantic {}
extension Array: ValueSemantic where Element: ValueSemantic {}
extension ContiguousArray: ValueSemantic where Element: ValueSemantic {}
extension ArraySlice: ValueSemantic where Element: ValueSemantic {}
extension Set: ValueSemantic where Element: ValueSemantic {}
extension Dictionary: ValueSemantic where Key: ValueSemantic, Value: ValueSemantic {}
extension Range: ValueSemantic where Bound: ValueSemantic {}
extension ClosedRange: ValueSemantic where Bound: ValueSemantic {}
extension PartialRangeFrom: ValueSemantic where Bound: ValueSemantic {}
extension PartialRangeUpTo: ValueSemantic where Bound: ValueSemantic {}
extension PartialRangeThrough: ValueSemantic where Bound: ValueSemantic {}
extension Result: ValueSemantic where Success: ValueSemantic, Failure: ValueSemantic {}
extension Refined: ValueSemantic {}
extension CheckedRefined: ValueSemantic {}

// MARK: - Foundation Immutable CoW Value Types

extension URL: ValueSemantic {}
extension URLComponents: ValueSemantic {}
extension Date: ValueSemantic {}
extension DateComponents: ValueSemantic {}
extension DateInterval: ValueSemantic {}
extension Data: ValueSemantic {}
extension UUID: ValueSemantic {}
extension Decimal: ValueSemantic {}
extension Locale: ValueSemantic {}
extension TimeZone: ValueSemantic {}
extension Calendar: ValueSemantic {}
extension IndexSet: ValueSemantic {}
extension CharacterSet: ValueSemantic {}
extension PersonNameComponents: ValueSemantic {}

// MARK: - Measurement Safe Unit Check (Report #20 §3)

@usableFromInline
internal protocol _RefinedMeasurementCheckable {
  func _hasMutableUnitReference() -> Bool
}

extension Measurement: _RefinedMeasurementCheckable {
  @usableFromInline
  internal func _hasMutableUnitReference() -> Bool {
    // Foundation's built-in singleton units (`UnitLength.meters`, `UnitMass.kilograms`, etc.)
    // have immortal read-only `_NSStatic_NSUnit*` runtime classes. Custom `Unit`/`Dimension`
    // subclasses (e.g. `final class MyUnit: Dimension { var bias: Double = 0 }`) or custom
    // `UnitConverter` subclasses can hold mutable state and MUST be rejected (Report #20 §3).
    let unitName = String(reflecting: type(of: self.unit))
    if unitName.hasPrefix("_NSStatic_NSUnit") { return false }
    // Linux (swift-corelibs-foundation) and custom `UnitX(symbol:converter:)` instances: accept only units that are
    // Foundation's own classes AND whose converter is a Foundation class too; any app-defined `Unit`,
    // `Dimension` or `UnitConverter` subclass can hold mutable state and is refused.
    guard unitName.hasPrefix("Foundation.") else { return true }
    if let dimension = self.unit as? Dimension {
      return !String(reflecting: type(of: dimension.converter)).hasPrefix("Foundation.")
    }
    return false
  }
}

// MARK: - CoreGraphics Value Types

#if canImport(CoreGraphics)
  extension CGFloat: ValueSemantic {}
  extension CGPoint: ValueSemantic {}
  extension CGSize: ValueSemantic {}
  extension CGRect: ValueSemantic {}
  extension CGVector: ValueSemantic {}
  extension CGAffineTransform: ValueSemantic {}
#endif

// MARK: - Internal Fast Container Element Checks

@usableFromInline
internal protocol _RefinedCollectionCheckable {
  func _hasMutableElementSemantics() -> Bool
}

extension Array: _RefinedCollectionCheckable {
  @usableFromInline
  internal func _hasMutableElementSemantics() -> Bool {
    if Element.self is any ValueSemantic.Type { return false }
    if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    if let first, _isPOD(Element.self) {
      if RefinedValueGuard.hasMutableReferenceSemantics(first) { return true }
      if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    }
    for elem in self {
      if RefinedValueGuard.hasMutableReferenceSemantics(elem) { return true }
    }
    return false
  }
}

extension ContiguousArray: _RefinedCollectionCheckable {
  @usableFromInline
  internal func _hasMutableElementSemantics() -> Bool {
    if Element.self is any ValueSemantic.Type { return false }
    if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    if let first, _isPOD(Element.self) {
      if RefinedValueGuard.hasMutableReferenceSemantics(first) { return true }
      if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    }
    for elem in self {
      if RefinedValueGuard.hasMutableReferenceSemantics(elem) { return true }
    }
    return false
  }
}

extension ArraySlice: _RefinedCollectionCheckable {
  @usableFromInline
  internal func _hasMutableElementSemantics() -> Bool {
    if Element.self is any ValueSemantic.Type { return false }
    if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    if let first, _isPOD(Element.self) {
      if RefinedValueGuard.hasMutableReferenceSemantics(first) { return true }
      if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    }
    for elem in self {
      if RefinedValueGuard.hasMutableReferenceSemantics(elem) { return true }
    }
    return false
  }
}

extension Set: _RefinedCollectionCheckable {
  @usableFromInline
  internal func _hasMutableElementSemantics() -> Bool {
    if Element.self is any ValueSemantic.Type { return false }
    if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    if let first, _isPOD(Element.self) {
      if RefinedValueGuard.hasMutableReferenceSemantics(first) { return true }
      if RefinedValueGuard.isCachedPurePODType(Element.self) { return false }
    }
    for elem in self {
      if RefinedValueGuard.hasMutableReferenceSemantics(elem) { return true }
    }
    return false
  }
}

extension Dictionary: _RefinedCollectionCheckable {
  @usableFromInline
  internal func _hasMutableElementSemantics() -> Bool {
    let keySafe =
      Key.self is any ValueSemantic.Type || RefinedValueGuard.isCachedPurePODType(Key.self)
    let valSafe =
      Value.self is any ValueSemantic.Type || RefinedValueGuard.isCachedPurePODType(Value.self)
    if keySafe && valSafe { return false }
    if let first = self.first {
      if !keySafe && _isPOD(Key.self) {
        if RefinedValueGuard.hasMutableReferenceSemantics(first.key) { return true }
      }
      if !valSafe && _isPOD(Value.self) {
        if RefinedValueGuard.hasMutableReferenceSemantics(first.value) { return true }
      }
      let keySafeNow = keySafe || RefinedValueGuard.isCachedPurePODType(Key.self)
      let valSafeNow = valSafe || RefinedValueGuard.isCachedPurePODType(Value.self)
      if keySafeNow && valSafeNow { return false }
    }
    for (k, v) in self {
      if !keySafe && RefinedValueGuard.hasMutableReferenceSemantics(k) { return true }
      if !valSafe && RefinedValueGuard.hasMutableReferenceSemantics(v) { return true }
    }
    return false
  }
}

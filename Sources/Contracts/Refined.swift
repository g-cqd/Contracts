import Foundation

/// A predicate over values of type `Value`, used to construct boundary-validated ``Refined``
/// values ("parse, don't validate").
public protocol RefinementPredicate<Value>: Sendable {
  associatedtype Value: Sendable
  /// Returns `true` iff `value` satisfies the refinement predicate.
  static func holds(_ value: Value) -> Bool
  /// Human-readable description of the predicate for diagnostics.
  static var description: String { get }
}

extension RefinementPredicate {
  public static var description: String { String(describing: Self.self) }
}

/// Error thrown when a value fails a ``RefinementPredicate`` at a runtime trust boundary.
public struct RefinementError: Error, Sendable, Equatable, CustomStringConvertible {
  public let predicate: String

  public init(predicate: String) {
    self.predicate = predicate
  }

  public var description: String {
    "value failed refinement predicate `\(predicate)`"
  }
}

/// A value of type `Value` validated against `Predicate` at construction time.
///
/// **Value-semantics requirement (H7):** `Value` must have value semantics (e.g., an immutable
/// `struct` or `enum`). Wrapping a mutable reference type (`class`), closure, `Unsafe*Pointer`,
/// `OpaquePointer`, `Unmanaged` reference, or user-defined `CustomReflectable` type allows
/// post-construction mutation or mirror spoofing that invalidates `Predicate.holds(rawValue)`.
///
/// Note: Foundation's `Data(bytesNoCopy:deallocator:.none)` and `String(bytesNoCopy:freeWhenDone:false)`
/// alias caller-managed buffers without exposing a public ownership query; callers constructing
/// `Refined<Data, _>` or `Refined<String, _>` from raw memory should pass copied/owned values.
///
/// Use `Refined` at untrusted runtime boundaries (parsing, decoding, external inputs); conform
/// pure-value user structs to ``ValueSemantic`` for zero-cost checks, or prefer static `@Spec` / `@Proof`.
public struct Refined<Value: Sendable, Predicate: RefinementPredicate>: Sendable
where Predicate.Value == Value {
  public let rawValue: Value

  /// Returns `nil` when `Predicate.holds(value)` is `false` or when `value` contains mutable
  /// reference/pointer/closure state whose post-construction mutation could break `Predicate` (H7).
  @inlinable
  public init?(_ value: Value) {
    guard !RefinedValueGuard.hasMutableReferenceSemantics(value), Predicate.holds(value) else {
      return nil
    }
    self.rawValue = value
  }

  /// Throws ``RefinementError`` when `Predicate.holds(value)` is `false` or when `value` contains
  /// mutable reference/pointer/closure state (H7).
  @inlinable
  public init(validating value: Value) throws(RefinementError) {
    guard !RefinedValueGuard.hasMutableReferenceSemantics(value) else {
      throw RefinementError(predicate: "value semantics required (reference/pointer type rejected)")
    }
    guard Predicate.holds(value) else {
      throw RefinementError(predicate: Predicate.description)
    }
    self.rawValue = value
  }
}

/// O(1)-cached value-semantics guard backing ``Refined`` (H7, Reports #16–#19).
public enum RefinedValueGuard {
  @usableFromInline
  internal final class TypeCache: @unchecked Sendable {
    static let shared = TypeCache()
    private let lock = NSLock()
    /// Only populated for types statically guaranteed to have fixed, non-polymorphic POD layout
    /// (`_isPOD(T.self)` AND pointer-free struct/tuple layout, OR `_isPOD(T.self)` with
    /// `MemoryLayout<T>.size < MemoryLayout<UnsafeRawPointer>.size` so no pointer can physically fit).
    private var entries: [ObjectIdentifier: Bool] = [:]

    func lookup(_ key: ObjectIdentifier) -> Bool? {
      lock.lock()
      defer { lock.unlock() }
      return entries[key]
    }

    func store(_ key: ObjectIdentifier, isSafeValue: Bool) {
      lock.lock()
      entries[key] = isSafeValue
      lock.unlock()
    }
  }

  /// Optimizer-inlined O(1) check for standard immutable primitive value types (~1 ns at `-O`).
  @inlinable
  public static func isPrimitiveValueType<T>(_ type: T.Type) -> Bool {
    type is any ValueSemantic.Type
  }

  /// Returns `true` if `value` is (or contains) a mutable class, closure, `Unsafe*Pointer`,
  /// `OpaquePointer`, `Unmanaged` reference, or untrusted `CustomReflectable` type.
  @inlinable
  public static func hasMutableReferenceSemantics<T>(_ value: T) -> Bool {
    if T.self is any ValueSemantic.Type { return false }
    if T.self is AnyClass {
      return !isImmutableStdlibClass(T.self)
    }
    return checkComplexValue(value, staticType: T.self)
  }

  @usableFromInline
  internal static func isCachedPurePODType<T>(_ type: T.Type) -> Bool {
    TypeCache.shared.lookup(ObjectIdentifier(type)) == true
  }

  @usableFromInline
  internal static func isImmutableStdlibClass(_ type: Any.Type) -> Bool {
    let name = String(reflecting: type)
    return name.hasPrefix("Swift.KeyPath<") || name.hasPrefix("Swift.PartialKeyPath<")
      || name == "Swift.AnyKeyPath"
  }

  @usableFromInline
  internal static func checkComplexValue<T>(_ value: T, staticType: T.Type) -> Bool {
    let key = ObjectIdentifier(staticType)
    if let cachedSafe = TypeCache.shared.lookup(key) {
      return !cachedSafe
    }
    if let checkable = value as? any _RefinedCollectionCheckable {
      return checkable._hasMutableElementSemantics()
    }
    if let measurement = value as? any _RefinedMeasurementCheckable {
      return measurement._hasMutableUnitReference()
    }
    let isPOD = _isPOD(staticType)
    // A POD type strictly smaller than a pointer (`< 8` bytes on 64-bit, e.g. payload-free enums)
    // cannot physically store any class ref, closure, existential, or 64-bit pointer in any case!
    let cannotFitPointer = isPOD && MemoryLayout<T>.size < MemoryLayout<UnsafeRawPointer>.size
    if cannotFitPointer && !(value is any CustomReflectable) {
      TypeCache.shared.store(key, isSafeValue: true)
      return false
    }
    let (rejected, sawVariantLayout) = inspectValueIteratively(value)
    // Sound caching invariant (Report #18 §4, Report #19 §3):
    // Only cache `isSafeValue = true` when `_isPOD(T.self)` is `true` AND no variant layout
    // (`enum`, `optional`, `collection`, `set`, `dictionary`) was encountered: a POD struct/tuple
    // with fixed fields cannot hold any class, closure, existential (`any P`), or optional class
    // in any other runtime instance, and every field was verified pointer-free & non-CustomReflectable.
    if !rejected && isPOD && !sawVariantLayout {
      TypeCache.shared.store(key, isSafeValue: true)
    }
    return rejected
  }

  private static func isUnsafePointerOrClosureType(_ typeName: String) -> Bool {
    typeName.contains("Swift.UnsafeMutablePointer<")
      || typeName.contains("Swift.UnsafeMutableBufferPointer<")
      || typeName.contains("Swift.UnsafeMutableRawPointer")
      || typeName.contains("Swift.UnsafeMutableRawBufferPointer")
      || typeName.contains("Swift.UnsafePointer<")
      || typeName.contains("Swift.UnsafeBufferPointer<")
      || typeName.contains("Swift.UnsafeRawPointer")
      || typeName.contains("Swift.UnsafeRawBufferPointer")
      || typeName.contains("Swift.OpaquePointer")
      || typeName.contains("Swift.Unmanaged<")
      || typeName.contains(" -> ") || typeName.contains("->")
  }

  private static func isTrustedStdlibReflectable(_ typeName: String) -> Bool {
    typeName.hasPrefix("Swift.Optional<")
      || typeName.hasPrefix("Swift.Array<")
      || typeName.hasPrefix("Swift.ContiguousArray<")
      || typeName.hasPrefix("Swift.ArraySlice<")
      || typeName.hasPrefix("Swift.Set<")
      || typeName.hasPrefix("Swift.Dictionary<")
      || typeName.hasPrefix("Swift.Range<")
      || typeName.hasPrefix("Swift.ClosedRange<")
      || typeName.hasPrefix("Swift.PartialRange")
      || typeName.hasPrefix("Swift.Result<")
      || typeName.hasPrefix("Swift.KeyPath<")
      || typeName.hasPrefix("Swift.PartialKeyPath<")
      || typeName == "Swift.AnyKeyPath"
  }

  private static func inspectValueIteratively(_ root: Any) -> (
    rejected: Bool, sawVariantLayout: Bool
  ) {
    var stack: [Any] = [root]
    var sawVariantLayout = false
    while let cur = stack.popLast() {
      if cur is any ValueSemantic { continue }
      if type(of: cur) == AnyHashable.self, let anyHashable = cur as? AnyHashable {
        sawVariantLayout = true
        stack.append(anyHashable.base)
        continue
      }
      if let checkable = cur as? any _RefinedCollectionCheckable {
        sawVariantLayout = true
        if checkable._hasMutableElementSemantics() { return (true, true) }
        continue
      }
      if let measurement = cur as? any _RefinedMeasurementCheckable {
        sawVariantLayout = true
        if measurement._hasMutableUnitReference() { return (true, true) }
        continue
      }
      let curType = type(of: cur)
      if let cachedSafe = TypeCache.shared.lookup(ObjectIdentifier(curType)), cachedSafe {
        continue
      }
      let typeName = String(reflecting: curType)
      if isUnsafePointerOrClosureType(typeName) { return (true, true) }
      // Reject user-defined `CustomReflectable` conformances whose `customMirror` could hide
      // reference-type stored properties (Report #18 §4, case 5).
      if cur is any CustomReflectable && !isTrustedStdlibReflectable(typeName) {
        return (true, true)
      }
      let mirror = Mirror(reflecting: cur)
      switch mirror.displayStyle {
      case .class:
        if !isImmutableStdlibClass(curType) { return (true, true) }
      case .enum, .optional, .collection, .set, .dictionary:
        sawVariantLayout = true
      default:
        break
      }
      for child in mirror.children {
        stack.append(child.value)
      }
    }
    return (false, sawVariantLayout)
  }
}

extension Refined: Equatable where Value: Equatable {}
extension Refined: Hashable where Value: Hashable {}

/// Runtime-checked property wrapper for stored properties that enforce a ``RefinementPredicate``
/// on initialization and every mutation.
///
/// Property wrappers carry runtime storage and precondition checks; for zero-cost static
/// verification of functions and invariants, prefer `@Spec` and `@Invariant`.
@propertyWrapper
public struct CheckedRefined<Value: Sendable, Predicate: RefinementPredicate>: Sendable
where Predicate.Value == Value {
  @usableFromInline
  internal var storage: Refined<Value, Predicate>

  @inlinable
  public init(wrappedValue: Value) {
    guard let validated = Refined<Value, Predicate>(wrappedValue) else {
      preconditionFailure("CheckedRefined violated `\(Predicate.description)`")
    }
    self.storage = validated
  }

  @inlinable
  public init(refined: Refined<Value, Predicate>) {
    self.storage = refined
  }

  @inlinable
  public var wrappedValue: Value {
    get { storage.rawValue }
    set {
      guard let validated = Refined<Value, Predicate>(newValue) else {
        preconditionFailure("CheckedRefined violated `\(Predicate.description)`")
      }
      storage = validated
    }
  }

  /// Projects the already-validated ``Refined`` witness value.
  @inlinable
  public var projectedValue: Refined<Value, Predicate> {
    storage
  }
}

extension CheckedRefined: Equatable where Value: Equatable {}
extension CheckedRefined: Hashable where Value: Hashable {}

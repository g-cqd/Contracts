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
/// `Unmanaged` reference, or user-defined `CustomReflectable` type allows post-construction
/// mutation or mirror spoofing that invalidates `Predicate.holds(rawValue)`.
///
/// Use `Refined` at untrusted runtime boundaries (parsing, decoding, external inputs); prefer
/// zero-cost `@Spec` / `@Proof` macros for internal static verification.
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

/// O(1)-cached value-semantics guard backing ``Refined`` (H7, Report #16 §5, Report #17 §6, Report #18 §4).
public enum RefinedValueGuard {
  @usableFromInline
  internal final class TypeCache: @unchecked Sendable {
    static let shared = TypeCache()
    private let lock = NSLock()
    /// Only populated for types statically guaranteed to have fixed, non-polymorphic POD layout
    /// (verified via `_isPOD(T.self)` AND pointer-free struct/tuple layout, so no other value of
    /// type `T` can ever hold a class, closure, existential, or unsafe pointer).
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
    type == Int.self || type == Int64.self || type == Int32.self || type == Int16.self
      || type == Int8.self || type == UInt.self || type == UInt64.self || type == UInt32.self
      || type == UInt16.self || type == UInt8.self || type == Bool.self || type == Double.self
      || type == Float.self || type == String.self || type == Substring.self
      || type == Character.self || type == StaticString.self
      || type == Int?.self || type == Int64?.self || type == Int32?.self || type == Int16?.self
      || type == Int8?.self || type == UInt?.self || type == UInt64?.self || type == UInt32?.self
      || type == UInt16?.self || type == UInt8?.self || type == Bool?.self || type == Double?.self
      || type == Float?.self || type == String?.self || type == Substring?.self
      || type == Character?.self
      || type == [Int].self || type == [Int64].self || type == [Int32].self
      || type == [UInt8].self || type == [String].self || type == [Substring].self
      || type == [Double].self || type == [Bool].self
  }

  /// Returns `true` if `value` is (or contains) a mutable class, closure, `Unsafe*Pointer`,
  /// `Unmanaged` reference, or untrusted `CustomReflectable` type.
  @inlinable
  public static func hasMutableReferenceSemantics<T>(_ value: T) -> Bool {
    if isPrimitiveValueType(T.self) { return false }
    if T.self is AnyClass {
      return !isImmutableStdlibClass(T.self)
    }
    return checkComplexValue(value, staticType: T.self)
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
    let isPOD = _isPOD(staticType)
    let (rejected, sawVariantLayout) = inspectValueIteratively(value)
    // Sound caching invariant (Report #18 §4):
    // - Only cache `isSafeValue = true` when `_isPOD(T.self)` is `true` AND no variant layout
    //   (`enum`, `optional`, `collection`, `set`, `dictionary`) was encountered: a POD struct/tuple
    //   with fixed fields CANNOT hold any class, closure, existential (`any P`), or optional class
    //   in any other runtime instance, and every field was verified pointer-free & non-CustomReflectable.
    // - Trusted Foundation CoW value types (`URL`, `Date`, `Data`, `UUID`, `Decimal`, `Locale`,
    //   `TimeZone`, `Calendar`) are also statically safe and cacheable.
    if !rejected {
      let typeName = String(reflecting: staticType)
      if isTrustedFoundationValueType(typeName) || (isPOD && !sawVariantLayout) {
        TypeCache.shared.store(key, isSafeValue: true)
      }
    }
    return rejected
  }

  private static func isTrustedFoundationValueType(_ typeName: String) -> Bool {
    typeName == "Foundation.URL" || typeName == "Foundation.Date" || typeName == "Foundation.Data"
      || typeName == "Foundation.UUID" || typeName == "Foundation.Decimal"
      || typeName == "Foundation.Locale" || typeName == "Foundation.TimeZone"
      || typeName == "Foundation.Calendar" || typeName == "Swift.String"
      || typeName == "Swift.Substring" || typeName.hasPrefix("Swift.KeyPath<")
      || typeName.hasPrefix("Swift.PartialKeyPath<") || typeName == "Swift.AnyKeyPath"
  }

  private static func isTrustedStdlibReflectable(_ typeName: String) -> Bool {
    isTrustedFoundationValueType(typeName)
      || typeName.hasPrefix("Swift.Optional<")
      || typeName.hasPrefix("Swift.Array<")
      || typeName.hasPrefix("Swift.ContiguousArray<")
      || typeName.hasPrefix("Swift.ArraySlice<")
      || typeName.hasPrefix("Swift.Set<")
      || typeName.hasPrefix("Swift.Dictionary<")
      || typeName.hasPrefix("Swift.Range<")
      || typeName.hasPrefix("Swift.ClosedRange<")
      || typeName.hasPrefix("Swift.PartialRange")
      || typeName == "Swift.Int" || typeName == "Swift.Int64" || typeName == "Swift.Int32"
      || typeName == "Swift.Int16" || typeName == "Swift.Int8" || typeName == "Swift.UInt"
      || typeName == "Swift.UInt64" || typeName == "Swift.UInt32" || typeName == "Swift.UInt16"
      || typeName == "Swift.UInt8" || typeName == "Swift.Bool" || typeName == "Swift.Double"
      || typeName == "Swift.Float" || typeName == "Swift.Character"
      || typeName == "Swift.Unicode.Scalar" || typeName == "Swift.StaticString"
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
      || typeName.contains("Swift.Unmanaged<")
      || typeName.contains(" -> ") || typeName.contains("->")
  }

  private static func inspectValueIteratively(_ root: Any) -> (
    rejected: Bool, sawVariantLayout: Bool
  ) {
    var stack: [Any] = [root]
    var sawVariantLayout = false
    while let cur = stack.popLast() {
      let curType = type(of: cur)
      let typeName = String(reflecting: curType)
      if isTrustedFoundationValueType(typeName) { continue }
      if isUnsafePointerOrClosureType(typeName) { return (true, true) }
      // Reject user-defined `CustomReflectable` conformances whose `customMirror` could hide
      // reference-type stored properties (Report #18 §4, case 5).
      if cur is any CustomReflectable && !isTrustedStdlibReflectable(typeName) {
        return (true, true)
      }
      if let cachedSafe = TypeCache.shared.lookup(ObjectIdentifier(curType)), cachedSafe {
        continue
      }
      let mirror = Mirror(reflecting: cur)
      switch mirror.displayStyle {
      case .class:
        return (true, true)
      case .enum, .optional, .collection, .set, .dictionary:
        // Variant or container types must never be cached as safe from a single runtime instance,
        // and EVERY element of a collection/set/dictionary must be checked (never first-only!).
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

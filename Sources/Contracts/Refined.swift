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
/// or `Unmanaged` reference allows post-construction mutation that invalidates `Predicate.holds(rawValue)`.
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

/// O(1)-cached value-semantics guard backing ``Refined`` (H7, Report #16 §5, Report #17 §6).
public enum RefinedValueGuard {
  @usableFromInline
  internal final class TypeCache: @unchecked Sendable {
    static let shared = TypeCache()
    private let lock = NSLock()
    /// `true` means the concrete type is verified pure value-semantic; `false` means rejected.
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
      || type == [Int].self || type == [Int64].self || type == [Int32].self
      || type == [UInt8].self || type == [String].self || type == [Substring].self
      || type == [Double].self || type == [Bool].self
  }

  /// Returns `true` if `value` is (or contains) a mutable class, closure, `Unsafe*Pointer`,
  /// or `Unmanaged` reference that could violate a refinement predicate after construction.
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
    let typeName = String(reflecting: staticType)
    let cacheable =
      !typeName.contains("Any") && !typeName.contains("any ")
      && !typeName.hasPrefix("Swift.Optional<")
    let (rejected, sawEmptyCollection) = inspectValueIteratively(value)
    if cacheable && !sawEmptyCollection {
      TypeCache.shared.store(key, isSafeValue: !rejected)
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

  private static func isUnsafePointerOrClosureType(_ typeName: String) -> Bool {
    typeName.hasPrefix("Swift.UnsafeMutablePointer<")
      || typeName.hasPrefix("Swift.UnsafeMutableBufferPointer<")
      || typeName == "Swift.UnsafeMutableRawPointer"
      || typeName == "Swift.UnsafeMutableRawBufferPointer"
      || typeName.hasPrefix("Swift.UnsafePointer<")
      || typeName.hasPrefix("Swift.UnsafeBufferPointer<")
      || typeName == "Swift.UnsafeRawPointer"
      || typeName == "Swift.UnsafeRawBufferPointer"
      || typeName.hasPrefix("Swift.Unmanaged<")
      || typeName.contains(" -> ") || typeName.contains("->")
  }

  private static func inspectValueIteratively(_ root: Any) -> (
    rejected: Bool, sawEmptyCollection: Bool
  ) {
    var stack: [Any] = [root]
    var sawEmptyCollection = false
    while let cur = stack.popLast() {
      let curType = type(of: cur)
      let typeName = String(reflecting: curType)
      if isTrustedFoundationValueType(typeName) { continue }
      if isUnsafePointerOrClosureType(typeName) { return (true, sawEmptyCollection) }
      let mirror = Mirror(reflecting: cur)
      if mirror.displayStyle == .class { return (true, sawEmptyCollection) }
      let isCollection =
        mirror.displayStyle == .collection || mirror.displayStyle == .set
        || mirror.displayStyle == .dictionary
      if isCollection {
        if mirror.children.isEmpty {
          sawEmptyCollection = true
          continue
        }
        let isHeterogeneous = typeName.contains("Any") || typeName.contains("any ")
        if !isHeterogeneous, let first = mirror.children.first {
          stack.append(first.value)
          continue
        }
      }
      for child in mirror.children {
        stack.append(child.value)
      }
    }
    return (false, sawEmptyCollection)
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

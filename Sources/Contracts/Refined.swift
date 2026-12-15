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
/// `struct` or `enum`). Wrapping a mutable reference type (`class`) allows post-construction
/// mutation through `rawValue` that invalidates `Predicate.holds(rawValue)`; for reference types,
/// wrap an immutable snapshot or encapsulate the state in an actor/struct instead.
///
/// Use `Refined` at untrusted runtime boundaries (parsing, decoding, external inputs); prefer
/// zero-cost `@Spec` / `@Proof` macros for internal static verification.
public struct Refined<Value: Sendable, Predicate: RefinementPredicate>: Sendable
where Predicate.Value == Value {
  public let rawValue: Value

  /// Returns `nil` when `Predicate.holds(value)` is `false` or when `value` contains a reference
  /// type (`class` instance) whose post-construction mutation could invalidate the predicate (H7, Report #14 D).
  public init?(_ value: Value) {
    guard !Self.containsReferenceType(value), Predicate.holds(value) else { return nil }
    self.rawValue = value
  }

  /// Throws ``RefinementError`` when `Predicate.holds(value)` is `false` or when `value` contains
  /// a reference type (`class` instance) (H7, Report #14 D).
  public init(validating value: Value) throws(RefinementError) {
    guard !Self.containsReferenceType(value) else {
      throw RefinementError(predicate: "value semantics required (reference type rejected)")
    }
    guard Predicate.holds(value) else {
      throw RefinementError(predicate: Predicate.description)
    }
    self.rawValue = value
  }

  /// Returns `true` for standard immutable scalar value types that can never transitively contain a
  /// class reference or closure; specialized & constant-folded by the optimizer to zero runtime cost!
  @inline(__always)
  private static func isPrimitiveValueType() -> Bool {
    Value.self == Int.self || Value.self == Int64.self || Value.self == Int32.self
      || Value.self == Int16.self || Value.self == Int8.self || Value.self == UInt.self
      || Value.self == UInt64.self || Value.self == UInt32.self || Value.self == UInt16.self
      || Value.self == UInt8.self || Value.self == Bool.self || Value.self == Double.self
      || Value.self == Float.self || Value.self == String.self || Value.self == Character.self
  }

  /// Iteratively inspects `value` via `Mirror` (unbounded, zero recursion) to reject direct classes,
  /// structs/collections/tuples wrapping class instances, and function/closure values that may capture
  /// mutable reference state (H7, Report #14 D, Report #16 §5 `r1_cap_bypass`, `r2_perf`).
  private static func containsReferenceType(_ root: Any) -> Bool {
    if isPrimitiveValueType() { return false }
    if Value.self is AnyClass { return true }
    var stack: [Any] = [root]
    while let cur = stack.popLast() {
      let mirror = Mirror(reflecting: cur)
      if mirror.displayStyle == .class { return true }
      if mirror.displayStyle == nil && mirror.children.isEmpty {
        let typeDesc = String(reflecting: type(of: cur))
        if typeDesc.contains(" -> ") || typeDesc.contains("->") { return true }
      }
      for child in mirror.children {
        stack.append(child.value)
      }
    }
    return false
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
  private var storage: Refined<Value, Predicate>

  public init(wrappedValue: Value) {
    guard let validated = Refined<Value, Predicate>(wrappedValue) else {
      preconditionFailure("CheckedRefined violated `\(Predicate.description)`")
    }
    self.storage = validated
  }

  public init(refined: Refined<Value, Predicate>) {
    self.storage = refined
  }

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
  public var projectedValue: Refined<Value, Predicate> {
    storage
  }
}

extension CheckedRefined: Equatable where Value: Equatable {}
extension CheckedRefined: Hashable where Value: Hashable {}

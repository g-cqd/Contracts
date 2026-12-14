/// Marker protocol for Swift 6 noncopyable (`~Copyable`) single-use typestate witnesses.
///
/// Analogous to Verus's `Tracked<T>` and Idris 2's multiplicity-1 linear values, a `LinearWitness`
/// lets the Swift compiler enforce protocol step ordering at zero runtime cost (for example,
/// requiring signature verification to mint a witness consumed by the next handshake transition).
public protocol LinearWitness: ~Copyable {}

/// Capability protocol for a `Claim` marker type that controls who may mint a ``ProofWitness``.
///
/// Because `ProofWitness.mint(with:)` requires a value of `Claim` (not merely `Claim.Type`), a
/// module that defines `public struct SignatureVerified: WitnessClaim { fileprivate init() {} }`
/// makes it **impossible** for external callers to forge `ProofWitness<SignatureVerified>` without
/// going through the module's establishing factory (H7 / K-1).
public protocol WitnessClaim: Sendable {}

/// A generic zero-size, single-use proof witness parameterized by a capability-bearing `Claim` type.
///
/// Define a `Claim` struct with a `private`/`fileprivate`/`internal` initializer in the
/// establishing module, and mint `ProofWitness<Claim>` via ``mint(with:)`` only after the
/// required check succeeds. Downstream APIs accept `consuming ProofWitness<Claim>` so the Swift
/// compiler statically rejects forged, bypassed, or replayed transitions.
public struct ProofWitness<Claim: WitnessClaim>: LinearWitness, ~Copyable, Sendable {
  private init() {}

  /// Mints a linear witness given a capability value of `Claim`.
  ///
  /// Only code that can construct a value of `Claim` can call this factory — external callers
  /// cannot forge a witness using `Claim.self` alone.
  public static func mint(with _: Claim) -> Self {
    Self()
  }

  /// Explicitly consumes and discharges the witness.
  public consuming func consume() {}
}

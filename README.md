# Contracts

Lightweight, zero-runtime-cost Swift 6 macros and refinement/witness primitives for formal verification (`@Spec`, `@Proof`, `@Invariant`, `@Pure`, `@ProofHint`, `@Snapshot`, `Refined`, and `LinearWitness`).

Designed for static verification with `fcheck` and `AemiFormal`. Release builds emit zero instructions; Debug builds type-check every contract clause directly inside `swiftc`.

## Trusted Computing Base & Scope (Contracts)

- **`@Spec`, `@Proof`, `@Invariant`, `@Pure`, `#loopInvariant`, `#proofAssert`, `#snapshot`** are **compile-time / static verification annotations only** — they emit **zero runtime assertions** in either Debug or Release builds. Verification happens exclusively when `fcheck verify` / `fcheck proofs` runs.
- **`ProofWitness<Claim: WitnessClaim>`** is capability-gated via `ProofWitness.mint(with: Claim)` so only modules that can construct `Claim` can mint a linear witness.
- **`Refined<Value, Predicate>`** enforces `Predicate.holds` at construction time for **value-semantic types** (`ValueSemantic` fast-path for stdlib/Foundation POD types plus recursive runtime inspection of stored fields and collection elements) and returns `nil` (fails closed without trapping) on reference types (`AnyClass`), wrapped references, closures, `Unsafe*Pointer`/`OpaquePointer`/`Unmanaged`, user `CustomReflectable` conformances, and non-Foundation `Measurement` units or converters.

## Usage

```swift
internal import Contracts

@Proof(.realizes, .smt2("tlsKeyUpdateThreshold"))
@Spec(
    ensures: [
        "result <= limit",
        "implies(margin <= limit, result + margin == limit)",
        "implies(margin > limit, result == 0)",
    ]
)
static func tlsKeyUpdateThreshold(limit: UInt64, margin: UInt64) -> UInt64 {
    limit >= margin ? limit - margin : 0
}
```

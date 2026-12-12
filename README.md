# Contracts

Lightweight, zero-runtime-cost Swift 6 macros and refinement/witness primitives for formal verification (`@Spec`, `@Proof`, `@Invariant`, `@Pure`, `@ProofHint`, `@Snapshot`, `Refined`, and `LinearWitness`).

Designed for static verification with `fcheck` and `AemiFormal`. Release builds emit zero instructions; Debug builds type-check every contract clause directly inside `swiftc`.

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

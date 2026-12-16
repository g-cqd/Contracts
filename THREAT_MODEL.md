# Threat model

Contracts is a library: `@Spec`, `@Proof`, `@Invariant`, `@Pure` macros that annotate code for `fcheck verify`, and the
run-time `Refined` / `CheckedRefined` wrappers that validate a value at a trust boundary (parsing, decoding, input).
The adversary is the *value* handed to `Refined` (and, at build time, the source text handed to a macro). The macros
only expand to inert annotations and never execute the predicate strings. The worst outcome is a `Refined` that was
accepted and whose predicate is false later, because the wrapped value shared mutable state.

## Inputs

| Input | Source | Trust | Limit | Tests |
|---|---|---|---|---|
| Value wrapped by `Refined` / `CheckedRefined` | caller (often decoded external data) | untrusted | a value containing a class instance, closure, `Unsafe*Pointer`, `OpaquePointer`, `Unmanaged`, a user `CustomReflectable`, or a `Measurement` with a custom unit is refused (`nil` / thrown), whatever the first value of the same type looked like; the per-type cache stores only types proven pointer-free | `an optional class field is rejected even after a nil-valued first construction`, `an enum with a class payload is rejected after a plain first case`, `an existential field holding a class is rejected after a struct first value`, `every array element is inspected, not only the first`, `a customMirror that hides a class is rejected`, `an OpaquePointer field is rejected`, `a Measurement with a custom mutable unit is rejected while a Foundation unit is accepted` |
| Predicate string in `@Spec` / `@Invariant` / `@Proof` | source of the annotated package | untrusted | parsed, never evaluated by the macro; malformed arguments produce diagnostics, not code | `live compiled functions with @Spec, @Proof, @Invariant, @Pure, and in-body hints work at zero cost` |
| Compiler, macro plugin and toolchain | build environment | trusted | — | |

## Trust boundaries

- **Caller → `Refined`.** `Refined.init?` and `init(validating:)` run the value-semantics guard before the predicate;
  a conforming `ValueSemantic` type skips run-time reflection because the conformance is a compile-time claim by its author.
- **Predicate → value.** A predicate is only meaningful for a value that cannot change afterwards, which is why shared
  mutable state is refused rather than checked.

## Residual risks

- The guard is a reflection heuristic: it cannot see through memory a value merely aliases, for example
  `Data(bytesNoCopy:deallocator:)` over a caller-owned buffer; callers should pass owned copies.
- A type that conforms to `ValueSemantic` is trusted: a wrong conformance (for example on a class wrapper) defeats the guard.
- `fcheck verify` proves properties of a model of a Swift subset, not of the compiled program.

import Contracts
import Foundation
import Testing

// Hostile-input suite for `Refined`'s value-semantics guard (Reports #16-#20): a reference that can be mutated
// after construction must never be accepted, whatever the first value of the same type looked like.

private final class SharedBox: @unchecked Sendable {
  var n: Int
  init(_ n: Int) { self.n = n }
}

private protocol HasValue: Sendable { var v: Int { get } }
private struct PlainValue: HasValue { let v: Int }
extension SharedBox: HasValue { fileprivate var v: Int { n } }

private struct OptionalHolder: Sendable {
  let k: Int
  let box: SharedBox?
}
private enum OptionalHolderOK: RefinementPredicate {
  static func holds(_ v: OptionalHolder) -> Bool { (v.box?.n ?? v.k) >= 0 }
}

private enum PayloadEnum: Sendable {
  case plain(Int)
  case boxed(SharedBox)
}
private enum PayloadOK: RefinementPredicate {
  static func holds(_ v: PayloadEnum) -> Bool {
    if case .boxed(let b) = v { return b.n >= 0 }
    return true
  }
}
private enum PayloadArrayOK: RefinementPredicate {
  static func holds(_ v: [PayloadEnum]) -> Bool { v.allSatisfy { PayloadOK.holds($0) } }
}

private struct ExistentialHolder: Sendable { let value: any HasValue }
private enum ExistentialOK: RefinementPredicate {
  static func holds(_ v: ExistentialHolder) -> Bool { v.value.v >= 0 }
}

private struct MirrorHider: Sendable, CustomReflectable {
  let box: SharedBox
  var customMirror: Mirror { Mirror(self, children: []) }
}
private enum MirrorOK: RefinementPredicate {
  static func holds(_ v: MirrorHider) -> Bool { v.box.n >= 0 }
}

private struct PointerHolder: @unchecked Sendable { let p: OpaquePointer? }
private enum PointerOK: RefinementPredicate {
  static func holds(_ v: PointerHolder) -> Bool { true }
}

private final class MutableUnit: Dimension, @unchecked Sendable {
  nonisolated(unsafe) var bias = 0.0
}
private enum MeasurementOK: RefinementPredicate {
  static func holds(_ v: Measurement<MutableUnit>) -> Bool { v.value >= 0 }
}
private enum LengthOK: RefinementPredicate {
  static func holds(_ v: Measurement<UnitLength>) -> Bool { v.value >= 0 }
}

@Suite("Refined hostile inputs")
struct RefinedHostileInputTests {
  @Test
  func `an optional class field is rejected even after a nil-valued first construction`() {
    #expect(Refined<OptionalHolder, OptionalHolderOK>(OptionalHolder(k: 1, box: nil)) != nil)
    #expect(
      Refined<OptionalHolder, OptionalHolderOK>(OptionalHolder(k: 1, box: SharedBox(1))) == nil)
  }

  @Test
  func `an enum with a class payload is rejected after a plain first case`() {
    #expect(Refined<PayloadEnum, PayloadOK>(.plain(1)) != nil)
    #expect(Refined<PayloadEnum, PayloadOK>(.boxed(SharedBox(1))) == nil)
  }

  @Test
  func `an existential field holding a class is rejected after a struct first value`() {
    #expect(
      Refined<ExistentialHolder, ExistentialOK>(ExistentialHolder(value: PlainValue(v: 1))) != nil)
    #expect(
      Refined<ExistentialHolder, ExistentialOK>(ExistentialHolder(value: SharedBox(1))) == nil)
  }

  @Test
  func `every array element is inspected, not only the first`() {
    #expect(Refined<[PayloadEnum], PayloadArrayOK>([.plain(0), .boxed(SharedBox(1))]) == nil)
    #expect(Refined<[PayloadEnum], PayloadArrayOK>([.plain(0), .plain(1)]) != nil)
  }

  @Test
  func `a customMirror that hides a class is rejected`() {
    #expect(Refined<MirrorHider, MirrorOK>(MirrorHider(box: SharedBox(1))) == nil)
  }

  @Test
  func `an OpaquePointer field is rejected`() {
    #expect(Refined<PointerHolder, PointerOK>(PointerHolder(p: nil)) == nil)
  }

  @Test
  func `a Measurement with a custom mutable unit is rejected while a Foundation unit is accepted`()
  {
    let mutable = Measurement(
      value: 1, unit: MutableUnit(symbol: "u", converter: UnitConverterLinear(coefficient: 1)))
    #expect(Refined<Measurement<MutableUnit>, MeasurementOK>(mutable) == nil)
    #expect(
      Refined<Measurement<UnitLength>, LengthOK>(Measurement(value: 1, unit: UnitLength.meters))
        != nil)
  }

  @Test
  func `plain value types and nested value containers are accepted`() {
    #expect(Refined<Int, NonNegative>(3) != nil)
    #expect(Refined<[[Int]], NonEmpty>([[1], [2, 3]]) != nil)
    #expect(Refined<[String: Int], NonEmptyDictionary>(["a": 1]) != nil)
  }
}

private enum NonNegative: RefinementPredicate {
  static func holds(_ v: Int) -> Bool { v >= 0 }
}
private enum NonEmpty: RefinementPredicate {
  static func holds(_ v: [[Int]]) -> Bool { !v.isEmpty }
}
private enum NonEmptyDictionary: RefinementPredicate {
  static func holds(_ v: [String: Int]) -> Bool { !v.isEmpty }
}

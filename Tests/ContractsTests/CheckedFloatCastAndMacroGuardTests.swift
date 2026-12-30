import Contracts
import ContractsMacros
import SwiftDiagnostics
import SwiftParser
import SwiftSyntax
import SwiftSyntaxMacroExpansion
import SwiftSyntaxMacros
import Testing

@Suite("CheckedFloatCast IEEE-754 Boundaries & Macro Purity / NaN Guards")
struct CheckedFloatCastAndMacroGuardTests {
  private static let macros: [String: any Macro.Type] = [
    "Spec": SpecMacro.self,
    "Invariant": InvariantMacro.self,
  ]

  private static func expand(_ source: String) -> [String] {
    let parsed = Parser.parse(source: source)
    let context = BasicMacroExpansionContext(
      lexicalContext: [],
      expansionDiscriminator: "",
      sourceFiles: [parsed: .init(moduleName: "TestModule", fullFilePath: "Test.swift")]
    )
    _ = parsed.expand(macros: macros) { syntax in
      BasicMacroExpansionContext(
        sharingWith: context, lexicalContext: syntax.allMacroLexicalContexts())
    }
    return context.diagnostics.map(\.message)
  }

  @Test("CheckedFloatCast rejects NaN, infinities, and IEEE-754 power-of-two rounding-up UB")
  func checkedFloatCastBoundaries() {
    // Non-finite inputs must always fail closed (`nil`).
    #expect(CheckedFloatCast.toInt64(Double.nan) == nil)
    #expect(CheckedFloatCast.toInt64(Double.infinity) == nil)
    #expect(CheckedFloatCast.toInt64(-Double.infinity) == nil)
    #expect(CheckedFloatCast.toUInt64(Double.nan) == nil)
    #expect(CheckedFloatCast.toInt32(Float.nan) == nil)
    #expect(CheckedFloatCast.toUInt32(Float.infinity) == nil)

    // Famous IEEE-754 rounding-up UB: `Double(Int64.max)` rounds UP to `2^63` (`0x1p63`)!
    #expect(CheckedFloatCast.toInt64(Double(Int64.max)) == nil)
    #expect(CheckedFloatCast.toInt64(Double(Int64.max).nextDown) == 9_223_372_036_854_774_784)
    #expect(CheckedFloatCast.toInt64(-0x1p63) == Int64.min)
    #expect(CheckedFloatCast.toInt64((-0x1p63 as Double).nextDown) == nil)

    // `Double(UInt64.max)` rounds UP to `2^64` (`0x1p64`)!
    #expect(CheckedFloatCast.toUInt64(Double(UInt64.max)) == nil)
    #expect(CheckedFloatCast.toUInt64(-1.0) == nil)
    #expect(CheckedFloatCast.toUInt64(-0.0) == 0)
    #expect(CheckedFloatCast.toUInt64(Double(UInt64.max).nextDown) != nil)

    // `Float(Int32.max)` rounds UP to `2^31` (`0x1p31`), `Float(UInt32.max)` rounds UP to `2^32`!
    #expect(CheckedFloatCast.toInt32(Float(Int32.max)) == nil)
    #expect(CheckedFloatCast.toInt32(-0x1p31 as Float) == Int32.min)
    #expect(CheckedFloatCast.toUInt32(Float(UInt32.max)) == nil)
    #expect(CheckedFloatCast.toInt32(Double(Int32.max)) == Int32.max)
    #expect(CheckedFloatCast.toInt32(Double(Int32.max) + 1.0) == nil)
    #expect(CheckedFloatCast.toUInt32(Double(UInt32.max)) == UInt32.max)
    #expect(CheckedFloatCast.toUInt32(Double(UInt32.max) + 1.0) == nil)

    // Small integer exact boundaries.
    #expect(CheckedFloatCast.toInt16(-32_768.0) == Int16.min)
    #expect(CheckedFloatCast.toInt16(32_767.9) == Int16.max)
    #expect(CheckedFloatCast.toInt16(32_768.0) == nil)
    #expect(CheckedFloatCast.toUInt16(65_535.9) == UInt16.max)
    #expect(CheckedFloatCast.toUInt16(65_536.0) == nil)
    #expect(CheckedFloatCast.toInt8(-128.0) == Int8.min)
    #expect(CheckedFloatCast.toInt8(128.0) == nil)
    #expect(CheckedFloatCast.toUInt8(255.9) == UInt8.max)
    #expect(CheckedFloatCast.toUInt8(256.0) == nil)
    #expect(CheckedFloatCast.toUInt8(-0.1) == nil)
  }

  @Test("SpecMacro and InvariantMacro reject force-unwraps, force-casts, and NaN equality hazards")
  func macroPurityAndNaNGuards() {
    let forceUnwrap = Self.expand(
      """
      @Spec(ensures: "result == x!")
      func f(_ x: Int?) -> Int { x ?? 0 }
      """
    )
    #expect(forceUnwrap.contains { $0.contains("pure expression") })

    let forceCast = Self.expand(
      """
      @Spec(ensures: "(x as! Int) > 0")
      func g(_ x: Any) -> Int { 1 }
      """
    )
    #expect(forceCast.contains { $0.contains("pure expression") })

    let nanSpec = Self.expand(
      """
      @Spec(requires: "x != .nan")
      func h(_ x: Double) -> Double { x }
      """
    )
    #expect(nanSpec.contains { $0.contains(".nan") })

    let nanInv = Self.expand(
      """
      @Invariant("value != Double.nan")
      struct Meter { var value: Double }
      """
    )
    #expect(nanInv.contains { $0.contains(".nan") })
  }
}

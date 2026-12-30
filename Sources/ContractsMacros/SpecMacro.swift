internal import SwiftDiagnostics
internal import SwiftParser
public import SwiftSyntax
internal import SwiftSyntaxBuilder
public import SwiftSyntaxMacros

/// Validates `@Spec(...)` clauses at compile time and emits a dead-stripped
/// signature type-check peer so `swiftc` catches parameter renames and type errors immediately.
public struct SpecMacro: PeerMacro {
  public static func expansion(
    of node: AttributeSyntax,
    providingPeersOf declaration: some DeclSyntaxProtocol,
    in context: some MacroExpansionContext
  ) throws -> [DeclSyntax] {
    let clauses = try extractClauses(from: node)
    for clause in clauses.requires {
      try validateExpression(clause, label: "requires")
    }
    for clause in clauses.ensures {
      try validateExpression(clause, label: "ensures")
    }
    if let decreases = clauses.decreases {
      try validateExpression(decreases, label: "decreases")
    }

    if let function = declaration.as(FunctionDeclSyntax.self) {
      // Protocol requirements have no body and cannot host a private peer stub.
      guard function.body != nil else { return [] }
      // Bare `@Spec()` (default total/trap-free contract with no expression clauses) needs no stub.
      guard !clauses.requires.isEmpty || !clauses.ensures.isEmpty || clauses.decreases != nil else {
        return []
      }
      // Report #14 D (`k4`, `k6`): local functions cannot declare `private` peers, and operator
      // functions (`+`, `-`, etc.) cannot form a valid `prefixed(__fcheck_spec_)` identifier;
      // clauses were already syntax-validated above, so omit the peer stub cleanly.
      let isLocal = context.lexicalContext.contains {
        $0.is(FunctionDeclSyntax.self) || $0.is(InitializerDeclSyntax.self)
          || $0.is(ClosureExprSyntax.self)
      }
      if isLocal || !isValidStubIdentifier(function.name.text) {
        return []
      }
      return [buildTypeCheckStub(for: function, clauses: clauses)]
    }

    if let initializer = declaration.as(InitializerDeclSyntax.self) {
      guard initializer.body != nil else { return [] }
      guard !clauses.requires.isEmpty || !clauses.ensures.isEmpty || clauses.decreases != nil else {
        return []
      }
      return [buildInitTypeCheckStub(for: initializer, clauses: clauses)]
    }

    throw MacroDiagnostic(
      "`@Spec` can only be attached to a function or initializer declaration",
      id: "spec-requires-function"
    )
  }

  struct ExtractedClauses {
    var requires: [String] = []
    var ensures: [String] = []
    var decreases: String?
  }

  private static func extractClauses(from node: AttributeSyntax) throws -> ExtractedClauses {
    var extracted = ExtractedClauses()
    guard case .argumentList(let arguments) = node.arguments else { return extracted }
    for argument in arguments {
      let label = argument.label?.text ?? ""
      switch label {
      case "requires":
        extracted.requires += try extractStringOrArray(argument.expression, label: "requires")
      case "ensures":
        extracted.ensures += try extractStringOrArray(argument.expression, label: "ensures")
      case "decreases":
        let values = try extractStringOrArray(argument.expression, label: "decreases")
        if let first = values.first { extracted.decreases = first }
      default:
        continue
      }
    }
    return extracted
  }

  private static func extractStringOrArray(_ expr: ExprSyntax, label: String) throws -> [String] {
    if expr.is(NilLiteralExprSyntax.self) { return [] }
    if let literal = expr.as(StringLiteralExprSyntax.self) {
      guard let text = staticStringLiteral(literal) else {
        throw MacroDiagnostic(
          "`@Spec` \(label) clause must be a static string literal without interpolation",
          id: "spec-interpolated-clause"
        )
      }
      return [text]
    }
    if let array = expr.as(ArrayExprSyntax.self) {
      var values: [String] = []
      for element in array.elements {
        guard let literal = element.expression.as(StringLiteralExprSyntax.self),
          let text = staticStringLiteral(literal)
        else {
          throw MacroDiagnostic(
            "`@Spec` \(label) array elements must be static string literals without interpolation",
            id: "spec-interpolated-clause"
          )
        }
        values.append(text)
      }
      return values
    }
    throw MacroDiagnostic(
      "`@Spec` \(label) must be a static string literal or array of static string literals",
      id: "spec-non-literal-clause"
    )
  }

  private static func validateExpression(_ source: String, label: String) throws {
    let trimmed = trimWhitespace(source)
    guard !trimmed.isEmpty else {
      throw MacroDiagnostic(
        "`@Spec` \(label) clause must not be empty",
        id: "spec-empty-clause"
      )
    }
    let parsed = Parser.parse(source: trimmed)
    guard parsed.statements.count == 1,
      let item = parsed.statements.first?.item,
      case .expr(let expr) = item,
      !parsed.hasError
    else {
      throw MacroDiagnostic(
        "`@Spec` \(label) clause `\(trimmed)` is not a valid Swift expression",
        id: "spec-invalid-expression"
      )
    }
    if containsImpureSyntax(Syntax(expr)) {
      throw MacroDiagnostic(
        "`@Spec` \(label) clause `\(trimmed)` must be a pure expression without assignments, force-unwraps, `as!`, or `try`/`await`",
        id: "spec-impure-expression"
      )
    }
    if containsNaNEqualityHazard(Syntax(expr)) {
      throw MacroDiagnostic(
        "`@Spec` \(label) clause `\(trimmed)` compares directly against `.nan` (always false/true in IEEE-754); use `.isNaN`",
        id: "spec-nan-comparison"
      )
    }
  }

  static func containsImpureSyntax(_ root: Syntax) -> Bool {
    var stack: [Syntax] = [root]
    while let node = stack.popLast() {
      if node.is(AssignmentExprSyntax.self)
        || node.is(AwaitExprSyntax.self)
        || node.is(TryExprSyntax.self)
        || node.is(ThrowStmtSyntax.self)
        || node.is(ForceUnwrapExprSyntax.self)
      {
        return true
      }
      if let asExpr = node.as(AsExprSyntax.self),
        asExpr.questionOrExclamationMark?.tokenKind == .exclamationMark
      {
        return true
      }
      if let unresolvedAs = node.as(UnresolvedAsExprSyntax.self),
        unresolvedAs.questionOrExclamationMark?.tokenKind == .exclamationMark
      {
        return true
      }
      if let op = node.as(BinaryOperatorExprSyntax.self) {
        let text = op.operator.text
        if text == "=" || (text.hasSuffix("=") && !["==", "!=", "<=", ">="].contains(text)) {
          return true
        }
      }
      for child in node.children(viewMode: .sourceAccurate) {
        stack.append(child)
      }
    }
    return false
  }

  static func containsNaNEqualityHazard(_ root: Syntax) -> Bool {
    var stack: [Syntax] = [root]
    while let node = stack.popLast() {
      if let seq = node.as(SequenceExprSyntax.self) {
        let elems = Array(seq.elements)
        for i in stride(from: 1, to: elems.count - 1, by: 2) {
          let op = elems[i].trimmedDescription
          guard op == "==" || op == "!=" else { continue }
          if isNaNReference(elems[i - 1]) || isNaNReference(elems[i + 1]) {
            return true
          }
        }
      }
      if let infix = node.as(InfixOperatorExprSyntax.self) {
        let op = infix.operator.trimmedDescription
        if (op == "==" || op == "!=")
          && (isNaNReference(infix.leftOperand) || isNaNReference(infix.rightOperand))
        {
          return true
        }
      }
      for child in node.children(viewMode: .sourceAccurate) {
        stack.append(child)
      }
    }
    return false
  }

  private static func isNaNReference(_ expr: ExprSyntax) -> Bool {
    guard let member = expr.as(MemberAccessExprSyntax.self) else { return false }
    let name = member.declName.baseName.text
    guard name == "nan" || name == "signalingNaN" else { return false }
    guard let base = member.base?.trimmedDescription else { return true }
    return ["Double", "Float", "Float16", "Float32", "Float64", "CGFloat"].contains(base)
  }

  private static func isValidStubIdentifier(_ rawName: String) -> Bool {
    let stripped = rawName.replacing("`", with: "")
    guard let first = stripped.unicodeScalars.first else { return false }
    let firstOK =
      (first.value >= 0x41 && first.value <= 0x5A) || (first.value >= 0x61 && first.value <= 0x7A)
      || first.value == 0x5F
    guard firstOK else { return false }
    return stripped.unicodeScalars.allSatisfy { s in
      (s.value >= 0x30 && s.value <= 0x39) || (s.value >= 0x41 && s.value <= 0x5A)
        || (s.value >= 0x61 && s.value <= 0x7A) || s.value == 0x5F
    }
  }

  private static func sanitizedStubSuffix(_ rawName: String) -> String {
    rawName.replacing("`", with: "")
  }

  private static func buildTypeCheckStub(
    for function: FunctionDeclSyntax,
    clauses: ExtractedClauses
  ) -> DeclSyntax {
    let isStatic = function.modifiers.contains {
      $0.name.tokenKind == .keyword(.static) || $0.name.tokenKind == .keyword(.class)
    }
    let staticPrefix = isStatic ? "static " : ""
    let generics = function.genericParameterClause?.trimmedDescription ?? ""
    let whereClause = function.genericWhereClause.map { " \($0.trimmedDescription)" } ?? ""

    var stubParams: [String] = []
    for param in function.signature.parameterClause.parameters {
      let first = param.firstName.text
      let second = param.secondName?.text
      let rawType = strippedParameterType(param.type)
      let cleanType = param.ellipsis != nil ? "[\(rawType)]" : rawType
      if let second {
        stubParams.append("\(first) \(second): \(cleanType)")
      } else {
        stubParams.append("\(first): \(cleanType)")
      }
    }
    let returnType = function.signature.returnClause?.type.trimmedDescription ?? "Void"
    stubParams.append("__fcheck_result result: \(returnType)")

    let allClauses = clauses.requires + clauses.ensures + (clauses.decreases.map { [$0] } ?? [])
    var helpers: [String] = []
    if allClauses.contains(where: { $0.contains("old(") }) {
      helpers.append(
        "    func old<__FCheckValue>(_ value: __FCheckValue) -> __FCheckValue { value }")
    }
    if allClauses.contains(where: { $0.contains("implies(") }) {
      helpers.append(
        "    func implies(_ antecedent: Bool, _ consequent: Bool) -> Bool { !antecedent || consequent }"
      )
    }
    let helperBlock = helpers.isEmpty ? "" : helpers.joined(separator: "\n") + "\n"

    var checks: [String] = []
    for clause in clauses.requires {
      checks.append("        let _: Bool = (\(clause))")
    }
    for clause in clauses.ensures {
      checks.append("        let _: Bool = (\(clause))")
    }
    if let decreases = clauses.decreases {
      checks.append("        let _ = (\(decreases))")
    }

    let suffix = sanitizedStubSuffix(function.name.text)
    let declText = """
      private \(staticPrefix)func __fcheck_spec_\(suffix)\(generics)(
          \(stubParams.joined(separator: ",\n    "))
      )\(whereClause) {
      \(helperBlock)    if false {
      \(checks.joined(separator: "\n"))
          }
      }
      """
    return DeclSyntax(stringLiteral: declText)
  }

  private static func buildInitTypeCheckStub(
    for initializer: InitializerDeclSyntax,
    clauses: ExtractedClauses
  ) -> DeclSyntax {
    let generics = initializer.genericParameterClause?.trimmedDescription ?? ""
    let whereClause = initializer.genericWhereClause.map { " \($0.trimmedDescription)" } ?? ""

    var stubParams: [String] = []
    for param in initializer.signature.parameterClause.parameters {
      let first = param.firstName.text
      let second = param.secondName?.text
      let cleanType = strippedParameterType(param.type)
      if let second {
        stubParams.append("\(first) \(second): \(cleanType)")
      } else {
        stubParams.append("\(first): \(cleanType)")
      }
    }

    let allClauses = clauses.requires + clauses.ensures + (clauses.decreases.map { [$0] } ?? [])
    var helpers: [String] = []
    if allClauses.contains(where: { $0.contains("old(") }) {
      helpers.append(
        "    func old<__FCheckValue>(_ value: __FCheckValue) -> __FCheckValue { value }")
    }
    if allClauses.contains(where: { $0.contains("implies(") }) {
      helpers.append(
        "    func implies(_ antecedent: Bool, _ consequent: Bool) -> Bool { !antecedent || consequent }"
      )
    }
    let helperBlock = helpers.isEmpty ? "" : helpers.joined(separator: "\n") + "\n"

    var checks: [String] = []
    for clause in clauses.requires {
      checks.append("        let _: Bool = (\(clause))")
    }
    for clause in clauses.ensures {
      checks.append("        let _: Bool = (\(clause))")
    }
    if let decreases = clauses.decreases {
      checks.append("        let _ = (\(decreases))")
    }

    let declText = """
      private func __fcheck_spec_init\(generics)(
          \(stubParams.joined(separator: ",\n    "))
      )\(whereClause) {
      \(helperBlock)    if false {
      \(checks.joined(separator: "\n"))
          }
      }
      """
    return DeclSyntax(stringLiteral: declText)
  }

  private static func strippedParameterType(_ type: TypeSyntax) -> String {
    var cur = type
    var hadOwnership = false
    while let attributed = cur.as(AttributedTypeSyntax.self) {
      let specs = attributed.specifiers.trimmedDescription
      if specs.contains("borrowing") || specs.contains("consuming") || specs.contains("__shared")
        || specs.contains("__owned")
      {
        hadOwnership = true
      }
      cur = attributed.baseType
    }
    var text = cur.trimmedDescription
    for prefix in ["borrowing ", "consuming ", "__shared ", "__owned "]
    where text.hasPrefix(prefix) {
      hadOwnership = true
      text = String(text.dropFirst(prefix.count))
    }
    if text.hasPrefix("inout ") {
      text = String(text.dropFirst(6))
    }
    // Report #14 D (`k8`): preserve `borrowing` so `~Copyable` parameters type-check cleanly!
    return hadOwnership ? "borrowing \(text)" : text
  }
}

func trimWhitespace(_ text: String) -> String {
  let trimmed = text.drop(while: \.isWhitespace)
  return String(trimmed.reversed().drop(while: \.isWhitespace).reversed())
}

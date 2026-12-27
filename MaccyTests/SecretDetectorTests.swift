import XCTest
@testable import Maccy

/// Every token here is made up. Prefixes are joined at run time so secret scanners stay quiet.
@MainActor
final class SecretDetectorTests: XCTestCase {
  private let body36 = "a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8"

  private func certain(_ values: String...) -> SecretDetector.Detection {
    .init(confidence: .certain, values: values)
  }

  func testKnownPrefixesAreCertain() {
    let tokens = [
      "ghp" + "_" + body36,
      "github" + "_pat_" + body36,
      "sk" + "-ant-api03-" + body36,
      "AKIA" + "IOSFODNN7EXAMPLE",
      "xoxb" + "-123456789012-" + body36,
      "glpat" + "-" + body36,
      "npm" + "_" + body36,
      "glpat" + "-" + body36 + ".01.0a1b2c3d4",
      "xoxe" + ".xoxp-1-" + body36,
      "ghs" + "_1234567_eyJhbGciOiJSUzI1NiJ9.eyJpc3MiOiIxIn0.c2ln_LWZha2U",
      // A part this version does not know yet must not be cut off.
      "ghp" + "_" + body36 + "~v9.new"
    ]
    for token in tokens {
      XCTAssertEqual(SecretDetector.detect(in: token), certain(token), token)
    }
  }

  func testTokenInsideLongerTextIsExtracted() {
    let token = "ghp" + "_" + body36
    XCTAssertEqual(SecretDetector.detect(in: "GITHUB_TOKEN=\(token)"), certain(token))
    let long = "glpat" + "-" + body36 + ".01.0a1b2c3d4"
    XCTAssertEqual(SecretDetector.detect(in: "The token is \(long)."), certain(long))
    XCTAssertEqual(SecretDetector.detect(in: "export GITHUB_TOKEN=\"\(token)\"\n# done"), certain(token))
  }

  func testSeveralTokensKeepTheirOrderWithoutDuplicates() {
    let first = "npm" + "_" + body36
    let second = "ghp" + "_" + body36
    XCTAssertEqual(SecretDetector.detect(in: "A=\(first)\nB=\(second)\nC=\(first)"), certain(first, second))
  }

  func testJWTIsCertain() {
    let jwt = "eyJhbGciOiJIUzI1NiJ9" + "." + "eyJzdWIiOiJmYWtlIn0" + "." + "c2lnbmF0dXJlLWZha2U"
    XCTAssertEqual(SecretDetector.detect(in: "Bearer \(jwt)"), certain(jwt))
  }

  func testPrivateKeyIsOneValue() {
    let key = "-----BEGIN " + "PRIVATE KEY-----\nQUJD\nREVG\n-----END PRIVATE KEY-----"
    XCTAssertEqual(SecretDetector.detect(in: "key:\n\(key)\n"), certain(key))
  }

  func testMavenServerCredentialsAreCertain() {
    let xml = "<server>\n<username>Ab3dEf</username>\n<password>\(body36)</password>\n</server>"
    XCTAssertEqual(SecretDetector.detect(in: xml), certain("Ab3dEf", body36))
  }

  func testMavenPlaceholdersAreIgnored() {
    XCTAssertNil(SecretDetector.detect(in: "<username>${env.USER}</username><password>${env.PASS}</password>"))
    XCTAssertNil(SecretDetector.detect(in: "<username>me</username><password>your-password</password>"))
  }

  func testRandomLookingWordIsLikely() {
    XCTAssertEqual(
      SecretDetector.detect(in: " \(body36)\n"),
      .init(confidence: .likely, values: [body36])
    )
  }

  func testOrdinaryTextIsNothing() {
    let ordinary = [
      "",
      "hello world, this is a sentence with 20 or more letters",
      "토큰은 ghp_ 로 시작합니다",
      "ghp_short",
      "sk-learn-is-a-python-machine-learning-library",
      "25a5588f3c1b9e7d6a4f2c8b0e1d3a5c7f9b2d4e",
      "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
      "https://example.com/a1B2c3D4e5F6g7H8i9J0",
      "/Users/me/project2/Sources/Main3/File4.swift",
      "feature/ABC-1234-add-login-page",
      "2026-12-27-token-vault-plan",
      "getUserInformationByIdentifier",
      "12345678901234567890"
    ]
    for text in ordinary {
      XCTAssertNil(SecretDetector.detect(in: text), text)
    }
  }

  func testLargeTextIsScannedQuickly() {
    let token = "ghp" + "_" + body36
    let text = String(repeating: "an ordinary log line with eyJ and sk- in it 12345\n", count: 15_000) + token
    let start = Date.now
    XCTAssertEqual(SecretDetector.detect(in: text), certain(token))
    XCTAssertLessThan(Date.now.timeIntervalSince(start), 0.5)
  }
}

import Foundation

// What this build lets people reach. The calculator pen is finished as code, tests and file format,
// but its reading is not yet dependable on every hand, so the first release leaves the tool, its
// settings and its intro out of the app. A page that already holds a calculator stroke still opens
// and draws: it is stored as a plain pen stroke (docs/FORMAT.md). Debug builds switch it back on with
// `--enable-calculator-pen`, which is how the calculator's UI tests run.
public enum Features {
  public static let calculatorPen: Bool = {
    #if DEBUG
      CommandLine.arguments.contains("--enable-calculator-pen")
    #else
      false
    #endif
  }()
}

extension InkTool {
  // The tools a person can reach in this build; `allCases` is every tool the file format knows.
  public static var available: [InkTool] {
    allCases.filter { $0 != .calculator || Features.calculatorPen }
  }
}

#if os(iOS)
import SwiftUI
import UIKit
import XCTest
@testable import DaysYet

final class AppColorContrastTests: XCTestCase {
    func testActionTextIsReadableOnAppSurfacesInEveryAppearance() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection {
                    $0.userInterfaceStyle = style
                    $0.accessibilityContrast = contrast
                }
                let accent = try color("AccentColor", traits: traits)
                let surfaces = [
                    try color("PanelColor", traits: traits),
                    UIColor(style == .dark ? DaysYetTheme.ink : DaysYetTheme.paper),
                    UIColor(style == .dark ? DaysYetTheme.inkShade : DaysYetTheme.paperShade)
                ]
                for surface in surfaces {
                    XCTAssertGreaterThanOrEqual(try contrastRatio(accent, surface), 4.5,
                                               "Action text must remain readable: \(traits)")
                }
            }
        }
    }

    func testSelectedDatesAndPrimaryButtonsHaveReadableText() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection {
                    $0.userInterfaceStyle = style
                    $0.accessibilityContrast = contrast
                }
                let fill = try color("AccentColor", traits: traits)
                let foreground = try color("OnAccentColor", traits: traits)
                XCTAssertGreaterThanOrEqual(try contrastRatio(foreground, fill), 4.5,
                                           "Filled selections must remain readable: \(traits)")
            }
        }
    }

    @MainActor
    func testProfileCoverStaysAbovePresentedContentAndOnlyAffectsItsWindows() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let other = UIWindow(windowScene: scene)
        let hidden = UIWindow(windowScene: scene)
        defer {
            for item in [window, other, hidden] {
                item.isHidden = true
                item.windowScene = nil
            }
        }
        window.isHidden = false
        other.isHidden = false
        let editor = UIView(frame: window.bounds)
        window.addSubview(editor)
        let initialCount = window.subviews.count
        let otherCount = other.subviews.count
        let hiddenCount = hidden.subviews.count
        ProfileSnapshotPrivacy.cover([window, hidden])
        let cover = try XCTUnwrap(window.subviews.last as? UILabel)
        XCTAssertEqual(cover.text, "DaysYet")
        XCTAssertEqual(cover.frame, window.bounds)
        let background = try XCTUnwrap(cover.backgroundColor)
        let text = try XCTUnwrap(cover.textColor)
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection {
                    $0.userInterfaceStyle = style
                    $0.accessibilityContrast = contrast
                }
                let ratio = try contrastRatio(text.resolvedColor(with: traits), background.resolvedColor(with: traits))
                XCTAssertGreaterThanOrEqual(ratio, 4.5)
            }
        }
        XCTAssertFalse(cover.isUserInteractionEnabled)
        XCTAssertTrue(cover.accessibilityElementsHidden)
        XCTAssertTrue(cover.autoresizingMask.contains([.flexibleWidth, .flexibleHeight]))
        XCTAssertEqual(hidden.subviews.count, hiddenCount)
        XCTAssertEqual(other.subviews.count, otherCount)

        let sheet = UIView(frame: window.bounds)
        window.addSubview(sheet)
        ProfileSnapshotPrivacy.cover([window])
        XCTAssertTrue(window.subviews.last === cover)
        XCTAssertEqual(window.subviews.count, initialCount + 2)
        ProfileSnapshotPrivacy.restore([other])
        XCTAssertTrue(cover.superview === window)
        ProfileSnapshotPrivacy.restore([window])
        ProfileSnapshotPrivacy.restore([window])
        XCTAssertNil(cover.superview)
        XCTAssertTrue(editor.superview === window)
        XCTAssertTrue(window.subviews.last === sheet)
    }

    private func color(_ name: String, traits: UITraitCollection) throws -> UIColor {
        let color = try XCTUnwrap(UIColor(named: name, in: Bundle(for: ProfileStore.self), compatibleWith: traits))
        return color.resolvedColor(with: traits)
    }

    private func contrastRatio(_ first: UIColor, _ second: UIColor) throws -> CGFloat {
        let a = try luminance(first)
        let b = try luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func luminance(_ color: UIColor) throws -> CGFloat {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(color.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        XCTAssertEqual(alpha, 1)
        func linear(_ component: CGFloat) -> CGFloat {
            component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
#endif

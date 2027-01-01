import Foundation
import Testing
@testable import Agency

@Test func reserveOnlyTheFoldInThisWindow() throws {
    let size = CGSize(width: 890, height: 626)
    let fold = CGRect(x: 415, y: -40, width: 26, height: 706)
    let split = try #require(WorkspaceDivision(size: size, reserved: [fold]))
    #expect(split.sideBySide)
    #expect(split.first.width == 407)
    #expect(split.second.width == 441)
    #expect(split.first.width + split.gap + split.second.width == size.width)
    #expect(split.first.height == size.height && split.second.height == size.height)
    #expect(split.first.width < fold.minX)
    #expect(size.width - split.second.width > fold.maxX)
    #expect(WorkspaceDivision(size: size, reserved: []) == nil)
    #expect(WorkspaceDivision(size: size, reserved: [fold.offsetBy(dx: -500, dy: 0)]) == nil)
    #expect(WorkspaceDivision(size: size, reserved: [CGRect(x: 440, y: 8, width: 8, height: 64)]) == nil)
}

@Test func tabletopHoldsTransportBelowTheFold() throws {
    let size = CGSize(width: 626, height: 890)
    let split = try #require(WorkspaceDivision(size: size, reserved: [
        CGRect(x: 0, y: 400, width: 626, height: 28)
    ]))
    #expect(!split.sideBySide)
    #expect(split.first.height == 392 && split.second.height == 454)
    #expect(split.first.height + split.gap + split.second.height == size.height)
    #expect(split.first.width == size.width && split.second.width == size.width)
    // A partial obstruction on the outer screen never forces two tiny columns.
    #expect(WorkspaceDivision(size: CGSize(width: 466, height: 678),
        reserved: [CGRect(x: 232, y: 0, width: 2, height: 678)]) == nil)
    #expect(WorkspaceDivision(size: .zero, reserved: [.zero]) == nil)
}

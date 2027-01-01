import Foundation
import Testing
@testable import Agency

@Test func deskTracksTheFingerAndClampsOnlyAtTheEdges() {
    let desk = FloatingDeskLayout(viewport: CGSize(width: 1180, height: 760),
                                  width: 530, contentHeight: 512, leading: 60, top: nil)
    #expect(desk.gripHeight == 44)
    #expect(desk.horizontal.origin(nil) == 60)
    #expect(desk.vertical.origin(nil) == 102)
    let x = desk.horizontal.moved(nil, by: 243)
    let y = desk.vertical.moved(nil, by: -57)
    #expect(abs(desk.horizontal.origin(x) - 303) < 0.001)
    #expect(abs(desk.vertical.origin(y) - 45) < 0.001)
    #expect(desk.horizontal.moved(x, by: 2000) == 1)
    #expect(desk.vertical.moved(y, by: -2000) == 0)
    #expect(desk.horizontal.origin(1) + 530 == CGFloat(1180 - 14))
    #expect(desk.vertical.origin(1) + 512 + desk.gripHeight == CGFloat(760 - 12))
}

@Test func deskRestoresAfterResizingAndKeyboardAvoidance() {
    let full = FloatingDeskLayout(viewport: CGSize(width: 820, height: 1080),
                                  width: 391, contentHeight: 535, leading: 42, top: nil)
    let y = full.vertical.moved(nil, by: 131)
    let before = full.vertical.origin(y)
    let keyboard = FloatingDeskLayout(viewport: CGSize(width: 820, height: 391),
                                      width: 391, contentHeight: 535, leading: 42, top: nil)
    #expect(keyboard.vertical.travel == 0)
    #expect(keyboard.scrollHeight == 323)
    #expect(keyboard.horizontal.travel > 0)
    let retained = keyboard.vertical.moved(y, by: -112)
    #expect(full.vertical.origin(retained) == before)
    let tile = FloatingDeskLayout(viewport: CGSize(width: 380, height: 430),
                                  width: 352, contentHeight: 782, leading: 14, top: 120)
    #expect(tile.gripHeight == 0)
    #expect(tile.scrollHeight == 406)
    #expect(tile.horizontal.moved(0.76, by: -60) == 0.76)
}

@Test func deskMovesFromVisiblePositionEvenIfTheDefaultWouldOverlapTheBottom() {
    let portrait = FloatingDeskLayout(viewport: CGSize(width: 600, height: 900),
                                      width: 544, contentHeight: 662, leading: 28, top: 290)
    let top = portrait.vertical.origin(nil)
    #expect(top == 182)
    #expect(portrait.vertical.origin(nil, by: -80) == top - 80)
    #expect(portrait.vertical.moved(nil, by: 0) == nil)
}

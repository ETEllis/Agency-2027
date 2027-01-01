import SwiftUI
import Testing
@testable import Agency

@Test func deskTracksTheFingerAndClampsOnlyAtTheEdges() {
    let desk = FloatingDeskLayout(viewport: CGSize(width: 1180, height: 760),
                                  width: 530, contentHeight: 512, leading: 60, top: nil)
    #expect(desk.canMove && !desk.scrolls)
    #expect(desk.horizontal.origin(nil) == 60)
    #expect(desk.vertical.origin(nil) == 124)
    let x = desk.horizontal.moved(nil, by: 243)
    let y = desk.vertical.moved(nil, by: -57)
    #expect(abs(desk.horizontal.origin(x) - 303) < 0.001)
    #expect(abs(desk.vertical.origin(y) - 67) < 0.001)
    #expect(desk.horizontal.moved(x, by: 2000) == 1)
    #expect(desk.vertical.moved(y, by: -2000) == 0)
    #expect(desk.horizontal.origin(1) + 530 == CGFloat(1180 - 14))
    #expect(desk.vertical.origin(1) + desk.scrollHeight == CGFloat(760 - 12))
}

@Test func deskRestoresAfterResizingAndKeyboardAvoidance() {
    let full = FloatingDeskLayout(viewport: CGSize(width: 820, height: 1080),
                                  width: 391, contentHeight: 535, leading: 42, top: nil)
    let y = full.vertical.moved(nil, by: 131)
    let before = full.vertical.origin(y)
    let keyboard = FloatingDeskLayout(viewport: CGSize(width: 820, height: 391),
                                      width: 391, contentHeight: 535, leading: 42, top: nil)
    #expect(keyboard.vertical.travel == 0)
    #expect(keyboard.scrollHeight == 367)
    #expect(keyboard.horizontal.travel > 0)
    let retained = keyboard.vertical.moved(y, by: -112)
    #expect(full.vertical.origin(retained) == before)
    let tile = FloatingDeskLayout(viewport: CGSize(width: 380, height: 430),
                                  width: 352, contentHeight: 782, leading: 14, top: 120)
    #expect(!tile.canMove && tile.scrolls)
    #expect(tile.scrollHeight == 406)
    #expect(tile.horizontal.moved(0.76, by: -60) == 0.76)
}

@Test func deskMovesFromVisiblePositionEvenIfTheDefaultWouldOverlapTheBottom() {
    let portrait = FloatingDeskLayout(viewport: CGSize(width: 600, height: 900),
                                      width: 544, contentHeight: 662, leading: 28, top: 290)
    let top = portrait.vertical.origin(nil)
    #expect(top == 226)
    #expect(portrait.vertical.origin(nil, by: -80) == top - 80)
    #expect(portrait.vertical.moved(nil, by: 0) == nil)
}

@Test func deskOnlyCatchesTheExposedSurface() {
    let paper = CGRect(x: 20, y: 20, width: 300, height: 210)
    let phone = CGRect(x: 342, y: 24, width: 50, height: 50)
    let tools = CGRect(x: 342, y: 70, width: 50, height: 52)
    let bounds = CGRect(x: 0, y: 0, width: 412, height: 420)
    let surface = DeskSurface(controls: [paper, phone, tools]).path(in: bounds)
    #expect(surface.contains(CGPoint(x: 11, y: 9)))
    #expect(surface.contains(CGPoint(x: 335, y: 50)))
    #expect(surface.contains(CGPoint(x: 198, y: 399)))
    #expect(!surface.contains(CGPoint(x: 95, y: 110)))
    #expect(!surface.contains(CGPoint(x: 350, y: 62)))
    #expect(!surface.contains(CGPoint(x: 350, y: 72)))
    #expect(!surface.contains(CGPoint(x: 200, y: -1)))
    let blank = DeskSurface(controls: [phone, tools]).path(in: bounds)
    #expect(blank.contains(CGPoint(x: 95, y: 110)))
}

@Test func shortenedDeskKeepsVerticalScrollAndHorizontalMovement() {
    let regular = FloatingDeskLayout(viewport: CGSize(width: 820, height: 1080),
                                     width: 412, contentHeight: 584, leading: 42, top: nil)
    let short = FloatingDeskLayout(viewport: CGSize(width: 820, height: 460),
                                   width: 412, contentHeight: 584, leading: 42, top: nil)
    let fixed = FloatingDeskLayout(viewport: CGSize(width: 409, height: 460),
                                   width: 381, contentHeight: 584, leading: 14, top: nil)
    #expect(regular.takesDrag(startingWith: CGSize(width: 0, height: 21)))
    #expect(short.takesDrag(startingWith: CGSize(width: -14, height: 1)))
    #expect(!short.takesDrag(startingWith: CGSize(width: 6, height: 18)))
    #expect(!short.takesDrag(startingWith: CGSize(width: 9, height: 9)))
    #expect(!fixed.takesDrag(startingWith: CGSize(width: 15, height: 1)))
}

@Test func deskGivesEveryAvailablePointBackToContent() {
    let full = FloatingDeskLayout(viewport: CGSize(width: 860, height: 624),
                                  width: 390, contentHeight: 600, leading: 44, top: nil)
    #expect(full.scrollHeight == 600)
    #expect(full.vertical.origin(nil) == 12)
    #expect(!full.scrolls)
    #expect(full.horizontal.travel == 442)
    for height in [0, 22, 150, 479, 683, 1130] {
        let layout = FloatingDeskLayout(viewport: CGSize(width: 752, height: height),
                                        width: 390, contentHeight: 600, leading: 44, top: nil)
        #expect(layout.scrollHeight > 0)
        #expect(layout.vertical.origin(0) >= 0)
        #expect(layout.vertical.origin(1) + layout.scrollHeight <= CGFloat(max(1, height)))
    }
}

@Test func verticalScrollDoesNotBecomeADragWhenTheFingerVeersSideways() {
    let layout = FloatingDeskLayout(viewport: CGSize(width: 880, height: 435),
                                    width: 412, contentHeight: 715, leading: 48, top: nil)
    var stroke = DeskStroke()
    stroke.track(CGSize(width: 1, height: 9), in: layout)
    stroke.track(CGSize(width: 93, height: 27), in: layout)
    #expect(stroke.moving == false)
    #expect(stroke.offset == .zero)
    var next = DeskStroke()
    next.track(CGSize(width: 9, height: 1), in: layout)
    next.track(CGSize(width: 41, height: 60), in: layout)
    #expect(next.moving == true)
    #expect(next.offset.width == 41)
    #expect(layout.vertical.origin(nil, by: next.offset.height) == 12)
}

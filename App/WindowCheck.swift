import AppKit

func checkEditor() throws {
    guard let screen = NSScreen.main, let context = bitmap(1200,1650), let image = context.makeImage() else {
        throw CaptureError.screen
    }
    let e = Editor(image,scale: 2,screen: screen)
    e.window.contentView?.layoutSubtreeIfNeeded()
    precondition(e.scroll.frame.width > 300 && e.scroll.frame.height > 100, "editor bounds")
    precondition(e.tools.segmentCount == 9 && e.copyButton.isEnabled, "initial controls")
    e.canvas.candidates = [CGRect(x: 10,y: 20,width: 40,height: 60)]
    e.canvas.update()
    precondition(!e.copyButton.isEnabled && !e.saveButton.isEnabled && !e.reader.isEnabled, "review gate")
    e.autoCover()
    precondition(e.canvas.marks.count == 1 && e.copyButton.isEnabled, "accept candidates")
    e.window.close()
    print("PASS: editor layout, controls and review interlock")
}

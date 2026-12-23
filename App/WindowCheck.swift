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

// Opt-in only. Sample the normal menu-bar process without launching Vision,
// drawing fixtures or requesting screen access.
func sampleIdleMemory() {
    for second in [3, 5, 7] {
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(second)) {
            var info = task_vm_info_data_t()
            let capacity = MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride
            var count = mach_msg_type_number_t(capacity)
            let status = withUnsafeMutablePointer(to: &info) { value in
                value.withMemoryRebound(to: integer_t.self, capacity: capacity) { pointer in
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), pointer, &count)
                }
            }
            guard status == KERN_SUCCESS else { exit(2) }
            print("Idle at \(second)s RSS=\(info.resident_size/1024) KiB, phys_footprint=\(info.phys_footprint/1024) KiB")
            if second == 7 { NSApp.terminate(nil) }
        }
    }
}

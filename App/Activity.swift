import Foundation

/// 后台任务登记处：还有事没做完，进程就不能空闲退出。
/// saving 的任务正在写用户的文件，连「退出」也要等它写完。只在主线程上用。
final class Activity {
    private(set) var running = 0
    private(set) var saving = 0
    var changed: (() -> Void)?

    /// 登记一件事，返回的闭包在结束时调用，多调一次也没关系。
    func begin(saving: Bool = false) -> () -> Void {
        running += 1
        if saving { self.saving += 1 }
        var open = true
        return {
            guard open else { return }
            open = false
            self.running -= 1
            if saving { self.saving -= 1 }
            self.changed?()
        }
    }
}

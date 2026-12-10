import Foundation
import QuartzCore

/// Where the time goes on each generated gap, in milliseconds.
///
/// The render thread only appends a row (a few dozen words, no formatting, no I/O), so tracing costs the
/// picture nothing. Every 2 s the stats timer puts the averages in the `live.log` line, and every 10 s it
/// rewrites `Diagnostics/gen.csv` with the last ~2 min of rows, which is how the pacing gets checked and tuned.
final class GenLog {
    /// Averages of the gaps since the last `flush()`, for the diagnostics panel. Read on the main thread.
    struct Averages {
        var samples = 0
        var mid = Double.nan, pool = Double.nan, proc = Double.nan, queue = Double.nan
        var idle = Double.nan, est = Double.nan, sleepAsked = Double.nan, sleep = Double.nan
        var drawable = Double.nan, present = Double.nan, busy = Double.nan, total = Double.nan
    }

    private(set) var averages = Averages()
    /// A moment that happens on Metal's own thread when the frame reaches the screen. Filled in later,
    /// so the row is written after the presents have landed.
    final class Mark {
        private let lock = NSLock()
        private var storage = Double.nan
        func set(_ ms: Double) { lock.lock(); storage = ms; lock.unlock() }
        var ms: Double { lock.lock(); defer { lock.unlock() }; return storage }
    }

    /// All times in ms. `queue` = arrival → the render thread starting on the frame (mailbox + wake),
    /// `mid` = the whole generation step (model calls plus pacing sleeps), `est` = the motion guard's estimate,
    /// `slp` = the pacing sleep before the real frame,
    /// `nd` = blocked in nextDrawable, `pres` = commit → on screen, `tot` = arrival → on screen.
    struct Row {
        var time = CACurrentMediaTime()
        var note = ""            // "ok 1/2", "guard"/"instant" (motion guard), "pre1/2"/"nil1/2" (no frame), Lookahead "warp"/"miss"/"idle"
        var gap = Double.nan
        var queue = Double.nan
        var mid = Double.nan
        var est = Double.nan
        var sleepAsked = Double.nan
        var slp = Double.nan
        var midND = Double.nan, realND = Double.nan
        var midDraw = Double.nan, midEncode = Double.nan, midCommit = Double.nan
        var realDraw = Double.nan, realEncode = Double.nan, realCommit = Double.nan
        var midPool = Double.nan, midProc = Double.nan
        var busy = Double.nan       // this gap's show(), start to end
        var idle = Double.nan       // how long the render thread sat idle before this frame
        var midPres: Mark?, realPres: Mark?, realTotal: Mark?
    }

    private var recent: [Row] = []      // last ~2 min, rewritten to gen.csv
    private var batch: [Row] = []       // rows since the last flush, for the averages
    private let lock = NSLock()
    private let startTime = CACurrentMediaTime()
    private var lastFlush = 0.0
    private var lastFileWrite = 0.0
    private let ioQueue = DispatchQueue(label: "tween.genlog", qos: .utility)
    private let url: URL = {
        let dir = DiagnosticsFolder.url
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("gen.csv")
    }()

    /// Render thread: remember one gap.
    func record(_ row: Row) {
        lock.lock(); batch.append(row); lock.unlock()
    }

    /// Main thread, every 2 s: write `gen.csv` and return the averages for the log line ("" when nothing ran).
    func flush() -> String {
        lock.lock()
        let rows = batch
        batch.removeAll(keepingCapacity: true)
        lock.unlock()
        if rows.isEmpty {
            if CACurrentMediaTime() - lastFlush > 3 { averages = Averages() }   // stale: stop showing it
            return ""
        }
        lastFlush = CACurrentMediaTime()

        recent.append(contentsOf: rows)
        if recent.count > 4000 { recent.removeFirst(recent.count - 4000) }   // ~2 min at 30 gaps/s
        // The file is for tuning only: refresh it every 10 s instead of rewriting it on every line.
        // Building the text is the expensive part (~400 KB of formatting), so it only happens on a write.
        if CACurrentMediaTime() - lastFileWrite > 10 {
            lastFileWrite = CACurrentMediaTime()
            writeFile()
        }

        func mean(_ pick: (Row) -> Double) -> Double {
            var sum = 0.0, n = 0
            for r in rows { let v = pick(r); if v.isFinite { sum += v; n += 1 } }
            return n == 0 ? .nan : sum / Double(n)
        }
        averages = Averages(samples: rows.count, mid: mean(\.mid), pool: mean(\.midPool), proc: mean(\.midProc),
                            queue: mean(\.queue), idle: mean(\.idle), est: mean(\.est),
                            sleepAsked: mean(\.sleepAsked), sleep: mean(\.slp), drawable: mean(\.realND),
                            present: mean { $0.realPres?.ms ?? .nan }, busy: mean(\.busy),
                            total: mean { $0.realTotal?.ms ?? .nan })
        return String(format: "mid=%.1f pool=%.1f proc=%.1f q=%.1f idle=%.1f est=%.1f slp=%.1f nd=%.1f pres=%.1f busy=%.1f tot=%.1f",
                      mean(\.mid), mean(\.midPool), mean(\.midProc), mean(\.queue), mean(\.idle), mean(\.est),
                      mean(\.slp), mean(\.realND), mean { $0.realPres?.ms ?? .nan }, mean(\.busy),
                      mean { $0.realTotal?.ms ?? .nan })
    }

    /// Rewrites gen.csv with the last ~2 min of rows on a background utility queue so the main thread
    /// never formats ~400 KB of CSV or waits on disk.
    private func writeFile() {
        let rows = recent
        let start = startTime
        let dest = url
        ioQueue.async {
            var text = "time_s,note,gap,queue,mid,est,sleep_asked,sleep,mid_nd,mid_pres,real_nd,real_pres,real_total,busy,mid_draw,mid_encode,mid_commit,real_draw,real_encode,real_commit,mid_pool,mid_proc,idle\n"
            text.reserveCapacity(rows.count * 110)
            for r in rows {
                text += String(format: "%.2f,%@,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f\n",
                               r.time - start, r.note, r.gap, r.queue, r.mid, r.est, r.sleepAsked, r.slp,
                               r.midND, r.midPres?.ms ?? .nan, r.realND, r.realPres?.ms ?? .nan, r.realTotal?.ms ?? .nan,
                               r.busy, r.midDraw, r.midEncode, r.midCommit, r.realDraw, r.realEncode, r.realCommit,
                               r.midPool, r.midProc, r.idle)
            }
            try? text.write(to: dest, atomically: true, encoding: .utf8)
        }
    }
}

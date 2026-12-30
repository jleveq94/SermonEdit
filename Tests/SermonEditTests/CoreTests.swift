import AVFoundation
import XCTest
@testable import SermonEdit

final class EditMathTests: XCTestCase {
    func testKeptSpansWithTrimAndCuts() {
        let cuts = [TimeSpan(start: 100, end: 160), TimeSpan(start: 150, end: 200), TimeSpan(start: 900, end: 1000)]
        let spans = EditMath.keptSpans(duration: 600, trimStart: 30, trimEnd: 500, cuts: cuts)
        XCTAssertEqual(spans.count, 2)
        XCTAssertEqual(spans[0].start, 30); XCTAssertEqual(spans[0].end, 100)
        XCTAssertEqual(spans[1].start, 200); XCTAssertEqual(spans[1].end, 500)
    }

    func testTimeMapRoundTrip() {
        let map = EditMath.timeMap(duration: 300, trimStart: 10, trimEnd: nil, cuts: [TimeSpan(start: 50, end: 70)])
        XCTAssertEqual(map.outputDuration, 270, accuracy: 1e-9)
        XCTAssertEqual(map.sourceTime(forOutput: 0), 10, accuracy: 1e-9)
        XCTAssertEqual(map.sourceTime(forOutput: 40), 70, accuracy: 1e-9)   // just after the cut
        XCTAssertEqual(map.outputTime(forSource: 80)!, 50, accuracy: 1e-9)
        XCTAssertNil(map.outputTime(forSource: 60))
    }

    func testSkipTarget() {
        let cuts = [TimeSpan(start: 50, end: 70)]
        XCTAssertNil(EditMath.skipTarget(for: 20, duration: 100, trimStart: 10, trimEnd: 90, cuts: cuts))
        XCTAssertEqual(EditMath.skipTarget(for: 55, duration: 100, trimStart: 10, trimEnd: 90, cuts: cuts), 70)
        XCTAssertEqual(EditMath.skipTarget(for: 2, duration: 100, trimStart: 10, trimEnd: 90, cuts: cuts), 10)
        XCTAssertEqual(EditMath.skipTarget(for: 95, duration: 100, trimStart: 10, trimEnd: 90, cuts: cuts), .infinity)
    }

    func testTimecode() {
        XCTAssertEqual(EditMath.timecode(0, fps: 30), "00:00:00:00")
        XCTAssertEqual(EditMath.timecode(3661.5, fps: 30), "01:01:01:15")
        XCTAssertEqual(EditMath.timecode(59.99, fps: 29.97), "00:00:59:29")
    }

    func testTitleOpacityFades() {
        let t = TitleOverlay(start: 10, duration: 6)
        XCTAssertEqual(t.opacity(at: 9), 0)
        XCTAssertEqual(t.opacity(at: 10.25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(t.opacity(at: 13), 1)
        XCTAssertEqual(t.opacity(at: 16), 0)
    }
}

final class ColorMathTests: XCTestCase {
    func testNeutralGradeIsIdentity() {
        let g = VideoGrade()
        XCTAssertTrue(ColorMath.cubeIsIdentity(g, hasLUT: false))
        for v in stride(from: 0.0, through: 1.0, by: 0.1) {
            let o = ColorMath.apply(g, lut: nil, r: v, g: v * 0.5, b: 1 - v)
            XCTAssertEqual(o.0, v, accuracy: 1e-9)
            XCTAssertEqual(o.1, v * 0.5, accuracy: 1e-9)
            XCTAssertEqual(o.2, 1 - v, accuracy: 1e-9)
        }
    }

    func testBrightnessKeepsBlackAndWhite() {
        var g = VideoGrade()
        g.brightness = 1
        let black = ColorMath.apply(g, lut: nil, r: 0, g: 0, b: 0)
        let white = ColorMath.apply(g, lut: nil, r: 1, g: 1, b: 1)
        let mid = ColorMath.apply(g, lut: nil, r: 0.4, g: 0.4, b: 0.4)
        XCTAssertEqual(black.0, 0, accuracy: 1e-9)
        XCTAssertEqual(white.0, 1, accuracy: 1e-9)
        XCTAssertGreaterThan(mid.0, 0.5)
    }

    func testWheelOffsetSumsToZero() {
        let o = ColorMath.wheelOffset(WheelValue(x: 0.3, y: -0.6, master: 0))
        XCTAssertEqual(o.0 + o.1 + o.2, 0, accuracy: 1e-9)
    }

    func testCubeSizeAndCorners() {
        let n = 8
        let cube = ColorMath.makeCube(VideoGrade(), lut: nil, dimension: n)
        XCTAssertEqual(cube.count, n * n * n * 4)
        // Last entry is white
        XCTAssertEqual(cube[cube.count - 4], 1, accuracy: 1e-6)
        XCTAssertEqual(cube[cube.count - 3], 1, accuracy: 1e-6)
        // Second entry is the next red step
        XCTAssertEqual(cube[4], Float(1.0 / Double(n - 1)), accuracy: 1e-6)
        XCTAssertEqual(cube[5], 0, accuracy: 1e-6)
    }
}

final class CubeLUTTests: XCTestCase {
    func testParseAndSampleIdentity() throws {
        var text = "TITLE \"identity\"\nLUT_3D_SIZE 2\n"
        for b in 0..<2 { for g in 0..<2 { for r in 0..<2 { text += "\(r) \(g) \(b)\n" } } }
        let lut = try CubeLUT(text: text)
        XCTAssertEqual(lut.size, 2)
        let o = lut.sample(0.25, 0.5, 0.75)
        XCTAssertEqual(o.0, 0.25, accuracy: 1e-6)
        XCTAssertEqual(o.1, 0.5, accuracy: 1e-6)
        XCTAssertEqual(o.2, 0.75, accuracy: 1e-6)
    }

    func testRejects1DLUT() {
        XCTAssertThrowsError(try CubeLUT(text: "LUT_1D_SIZE 4\n0 0 0\n"))
    }
}

final class LoudnessTests: XCTestCase {
    func testStereoSineAtMinus20dBFSIsAboutMinus20LUFS() {
        let sr = 48_000.0
        let n = Int(sr * 5)
        let amp = Float(0.1) // -20 dBFS peak
        var ch = [Float](repeating: 0, count: n)
        for i in 0..<n { ch[i] = amp * Float(sin(2 * Double.pi * 997 * Double(i) / sr)) }
        let meter = LoudnessMeter(sampleRate: sr)
        meter.process([ch, ch])
        let l = try! XCTUnwrap(meter.integratedLoudness)
        XCTAssertEqual(l, -20, accuracy: 0.05)
        XCTAssertEqual(meter.samplePeakDB, -20, accuracy: 0.1)
    }

    func testSilenceHasNoLoudness() {
        let meter = LoudnessMeter(sampleRate: 48_000)
        meter.process([[Float](repeating: 0, count: 48_000), [Float](repeating: 0, count: 48_000)])
        XCTAssertNil(meter.integratedLoudness)
    }
}

final class WhiteBalanceTests: XCTestCase {
    private func linear(_ r: Double, _ g: Double, _ b: Double) -> (Double, Double, Double) {
        (WhiteBalanceMath.decode(r / 255), WhiteBalanceMath.decode(g / 255), WhiteBalanceMath.decode(b / 255))
    }

    private func apply(_ wb: WhiteBalance, _ c: (Double, Double, Double)) -> (Double, Double, Double) {
        (c.0 * wb.r, c.1 * wb.g, c.2 * wb.b)
    }

    func testNeutralPickMakesSampleGrey() throws {
        let sample = (0.30, 0.25, 0.18)                       // warm-tinted grey
        let wb = try WhiteBalanceMath.balance(for: sample, target: .neutral).get()
        let out = apply(wb, sample)
        XCTAssertEqual(out.0, out.1, accuracy: 1e-9)
        XCTAssertEqual(out.1, out.2, accuracy: 1e-9)
    }

    func testSkinPickLandsOnSkinLine() throws {
        // ColorChecker "light skin" under a greenish, cool light.
        let skin = linear(194, 150, 130)
        let cast = (skin.0 * 0.85, skin.1 * 1.1, skin.2 * 1.15)
        let wb = try WhiteBalanceMath.balance(for: cast, target: .skin).get()
        XCTAssertEqual(WhiteBalanceMath.vectorscopeAngle(apply(wb, cast)), WhiteBalanceMath.skinLineDegrees, accuracy: 0.5)
        // Should mostly undo the cast: red up, green and blue down.
        XCTAssertGreaterThan(wb.r, wb.g)
        XCTAssertGreaterThan(wb.r, wb.b)
    }

    func testSkinPickOnNaturalSkinChangesLittle() throws {
        for s in [linear(194, 150, 130), linear(115, 82, 68)] {   // ColorChecker light & dark skin
            let wb = try WhiteBalanceMath.balance(for: s, target: .skin).get()
            for g in [wb.r, wb.g, wb.b] { XCTAssertEqual(g, 1, accuracy: 0.12) }
        }
    }

    func testWarmCastIsCooled() throws {
        let skin = linear(115, 82, 68)
        let tungsten = (skin.0 * 1.3, skin.1, skin.2 * 0.65)
        let wb = try WhiteBalanceMath.balance(for: tungsten, target: .skin).get()
        XCTAssertGreaterThan(wb.b, wb.r)
    }

    func testRejectsDarkAndClipped() {
        XCTAssertEqual(WhiteBalanceMath.balance(for: (0.001, 0.001, 0.001), target: .skin), .failure(.tooDark))
        XCTAssertEqual(WhiteBalanceMath.balance(for: (1.0, 0.99, 0.98), target: .neutral), .failure(.clipped))
    }

    func testOldProjectsStillDecode() throws {
        let json = #"{"exposure":0.5,"brightness":0,"contrast":0,"highlights":0,"shadows":0,"blacks":0,"temperature":10,"tint":0,"saturation":1,"vibrance":0,"lift":{"x":0,"y":0,"master":0},"gamma":{"x":0,"y":0,"master":0},"gain":{"x":0,"y":0,"master":0},"denoise":0,"sharpen":0,"lutIntensity":1}"#
        let g = try JSONDecoder().decode(VideoGrade.self, from: Data(json.utf8))
        XCTAssertEqual(g.exposure, 0.5)
        XCTAssertEqual(g.temperature, 10)
        XCTAssertTrue(g.whiteBalance.isNeutral)
        // And round-trips with the new field.
        var h = g; h.whiteBalance = WhiteBalance(r: 1.1, g: 0.95, b: 1.2)
        XCTAssertEqual(try JSONDecoder().decode(VideoGrade.self, from: JSONEncoder().encode(h)), h)
    }
}

final class ColorMatchTests: XCTestCase {
    func testProfileMatchHitsSavedSkinExactly() throws {
        // A speaker's saved skin target, then a new week with a different, warmer light.
        let target = (angle: 125.0, chroma: 0.22)
        let skin = (WhiteBalanceMath.decode(0.70), WhiteBalanceMath.decode(0.53), WhiteBalanceMath.decode(0.45))
        let newWeek = (skin.0 * 1.2, skin.1, skin.2 * 0.75)
        let wb = try WhiteBalanceMath.balance(for: newWeek, skinAngle: target.angle, skinChroma: target.chroma, pull: 1).get()
        let stats = WhiteBalanceMath.skinStats((newWeek.0 * wb.r, newWeek.1 * wb.g, newWeek.2 * wb.b))
        XCTAssertEqual(stats.angle, target.angle, accuracy: 0.5)
        XCTAssertEqual(stats.chroma, target.chroma, accuracy: 0.01)
    }

    func testSkinMeasureOfColorCheckerSkinIsOnSkinLine() {
        let m = SkinMeasure(r: 194 / 255, g: 150 / 255, b: 130 / 255)
        XCTAssertEqual(m.angle, WhiteBalanceMath.skinLineDegrees, accuracy: 3)
        XCTAssertEqual(m.hueDescription, "On the skin-tone line")
    }

    func testScopeHistogramsOfFlatGrey() {
        let w = 8, h = 4
        let rgba = [UInt8]((0..<(w * h)).flatMap { _ in [UInt8(128), 128, 128, 255] })
        let r = ScopeAnalyzer.histograms(rgba: rgba, width: w, height: h)
        XCTAssertEqual(r.samples, w * h)
        XCTAssertEqual(r.waveform.reduce(0, +), w * h)
        // Grey has no colour: everything lands in the vectorscope's centre bin.
        let vs = ScopeAnalyzer.vectorSize
        XCTAssertEqual(r.vector[(vs / 2) * vs + vs / 2], w * h)
        // All in one brightness row (about 50%).
        let rows = Set(r.waveform.indices.filter { r.waveform[$0] > 0 }.map { $0 / ScopeAnalyzer.waveformSize.width })
        XCTAssertEqual(rows.count, 1)
    }

    func testPatchAverage() {
        let w = 4, h = 4
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) { rgba[i * 4] = i < 8 ? 255 : 0; rgba[i * 4 + 3] = 255 }   // top half red
        let top = ScopeAnalyzer.average(rgba: rgba, width: w, height: h, rect: CGRect(x: 0, y: 0, width: 4, height: 2))!
        XCTAssertEqual(top.luma, 0.2126, accuracy: 1e-6)
        let bottom = ScopeAnalyzer.average(rgba: rgba, width: w, height: h, rect: CGRect(x: 0, y: 2, width: 4, height: 2))!
        XCTAssertEqual(bottom.luma, 0, accuracy: 1e-6)
    }

    func testProfileRoundTrip() throws {
        let p = ColorMatchProfile(name: "Pastor", skinAngle: 123, skinChroma: 0.2, faceLuma: 0.62, faceCb: -0.05, faceCr: 0.07, look: VideoGrade())
        XCTAssertEqual(try JSONDecoder().decode(ColorMatchProfile.self, from: JSONEncoder().encode(p)), p)
    }
}

final class AudioCleanupTests: XCTestCase {
    func testOldProjectWithIsolationOffMigratesToZero() throws {
        let json = #"{"channelMode":"stereo","voiceIsolation":false,"voiceIsolationAmount":0.6,"lowCutEnabled":true,"lowCutFrequency":80,"warmth":0,"mudCut":0,"presence":0,"air":0,"levelerEnabled":true,"levelerAmount":0.5,"gateEnabled":false,"gateAmount":0.3,"previewGain":0,"plugins":[]}"#
        let s = try JSONDecoder().decode(AudioSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.voiceIsolationAmount, 0)
        XCTAssertEqual(s.deReverb, 0)
    }

    func testOldProjectWithIsolationOnKeepsAmount() throws {
        let json = #"{"voiceIsolation":true,"voiceIsolationAmount":0.7}"#
        let s = try JSONDecoder().decode(AudioSettings.self, from: Data(json.utf8))
        XCTAssertEqual(s.voiceIsolationAmount, 0.7)
    }

    func testNewSettingsRoundTrip() throws {
        var s = AudioSettings()
        s.voiceIsolationAmount = 0.4
        s.deReverb = 0.35
        let back = try JSONDecoder().decode(AudioSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.voiceIsolationAmount, 0.4)
        XCTAssertEqual(back.deReverb, 0.35)
    }

    private func run(_ k: DSPKernel, _ params: [AUParameterAddress: Float], _ x: [Float]) throws -> [Float] {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        for (a, v) in params { k.setParameter(a, v) }
        try k.prepare(format: fmt, maxFrames: 512)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 512)!
        var out: [Float] = []
        var ts = AudioTimeStamp()
        var start = 0
        while start < x.count {
            let n = min(512, x.count - start)
            buf.frameLength = AVAudioFrameCount(n)
            for i in 0..<n { buf.floatChannelData![0][i] = x[start + i] }
            let list = UnsafeMutableAudioBufferListPointer(buf.mutableAudioBufferList)
            k.process(input: list, output: list, frames: n, timestamp: &ts)
            out += (0..<n).map { buf.floatChannelData![0][$0] }
            start += n
        }
        k.deallocate()
        return out
    }

    private func power(_ y: [Float], _ r: Range<Int>) -> Double {
        r.reduce(0.0) { $0 + Double(y[$1]) * Double(y[$1]) } / Double(r.count)
    }

    func testCleanupOffIsExactPassThrough() throws {
        var g = SystemRandomNumberGenerator()
        let x = (0..<20_000).map { _ in Float.random(in: -0.5...0.5, using: &g) }
        let k = SpeechCleanupKernel()
        XCTAssertEqual(try run(k, [0: 0, 1: 0], x), x)
        XCTAssertEqual(k.latencySamples, 0)
    }

    func testNoiseReductionLowersSteadyNoiseButKeepsTone() throws {
        // A steady 400 Hz "voice" for 1 s every 2 s, over constant hiss.
        let sr = 48_000, len = sr * 8
        var rng = SystemRandomNumberGenerator()
        let x: [Float] = (0..<len).map { i in
            let t = Double(i) / Double(sr)
            let voice = t.truncatingRemainder(dividingBy: 2) < 1 ? 0.3 * sin(2 * .pi * 400 * t) : 0
            return Float(voice) + Float.random(in: -0.02...0.02, using: &rng)
        }
        let y = try run(SpeechCleanupKernel(), [0: 0.6], x)
        let d = SpeechCleanupKernel.n
        // Pause 5.2–5.8 s (output is delayed by n samples).
        let pauseIn = power(x, (sr * 52 / 10)..<(sr * 58 / 10))
        let pauseOut = power(y, (sr * 52 / 10 + d)..<(sr * 58 / 10 + d))
        XCTAssertLessThan(10 * log10(pauseOut / pauseIn), -8, "noise in the pauses should drop clearly")
        let toneIn = power(x, (sr * 42 / 10)..<(sr * 48 / 10))
        let toneOut = power(y, (sr * 42 / 10 + d)..<(sr * 48 / 10 + d))
        XCTAssertGreaterThan(10 * log10(toneOut / toneIn), -1, "the voice itself should stay at its level")
    }

    func testDeReverbReducesTail() throws {
        // Bursts of "speech" (noise) in a room with a 1.2 s reverb tail.
        let sr = 48_000
        var rng = SystemRandomNumberGenerator()
        let len = sr * 3
        let dry: [Float] = (0..<len).map { i in
            let t = Double(i) / Double(sr)
            return t.truncatingRemainder(dividingBy: 0.6) < 0.25 ? Float.random(in: -0.5...0.5, using: &rng) : 0
        }
        // Schroeder comb reverb with a 1.2 s decay (fast to generate).
        var wet = dry
        for d in [1557, 1617, 1491, 1422] {
            let g = Float(pow(10, -3 * Double(d) / (1.2 * Double(sr))))
            var y = [Float](repeating: 0, count: len)
            for i in 0..<len { y[i] = dry[i] + (i >= d ? g * y[i - d] : 0) }
            for i in 0..<len { wet[i] += 0.25 * (y[i] - dry[i]) }
        }
        func ratio(_ y: [Float], shift: Int) -> Double {
            var speech = 0.0, gaps = 0.0, ns = 0, ng = 0
            for i in sr..<(len - shift) {
                let v = Double(y[i + shift]), t = Double(i) / Double(sr)
                let ph = t.truncatingRemainder(dividingBy: 0.6)
                if ph < 0.25 { speech += v * v; ns += 1 } else if ph > 0.32 && ph < 0.58 { gaps += v * v; ng += 1 }
            }
            return 10 * log10((speech / Double(ns)) / (gaps / Double(ng) + 1e-20))
        }
        let before = ratio(try run(SpeechCleanupKernel(), [1: 0], wet), shift: 0)
        let after = ratio(try run(SpeechCleanupKernel(), [1: 1], wet), shift: SpeechCleanupKernel.n)
        XCTAssertGreaterThan(after - before, 4, "speech-to-tail ratio should improve by several dB")
    }

    func testLimiterNeverPassesCeiling() throws {
        let sr = 48_000
        var rng = SystemRandomNumberGenerator()
        let x: [Float] = (0..<sr).map { i in
            let t = Double(i) / Double(sr)
            return Float(0.5 * sin(2 * .pi * 220 * t)) * Float.random(in: 0.2...1, using: &rng)
        }
        let k = LimiterKernel()
        let y = try run(k, [0: 12, 1: -1, 2: 1], x)
        let peak = y.map { abs($0) }.max() ?? 0
        XCTAssertLessThanOrEqual(20 * log10(Double(peak)), -1.0, "no sample may pass the -1 dB ceiling")
        XCTAssertGreaterThan(20 * log10(Double(peak)), -2.0, "loud parts should come up close to the ceiling")
    }

    func testLimiterBelowCeilingOnlyAppliesGain() throws {
        let x: [Float] = (0..<9_600).map { Float(0.05 * sin(Double($0) * 0.05)) }
        let k = LimiterKernel()
        let y = try run(k, [0: 6, 1: -1, 2: 1], x)
        let lat = k.latencySamples
        let g = Float(pow(10, 6.0 / 20))
        // After the gain glide (~20 ms), output = input × gain, delayed by the look-ahead.
        for i in 4_800..<(x.count - lat) { XCTAssertEqual(y[i + lat], x[i] * g, accuracy: 1e-4) }
    }

    func testNewLimiterSettingsDefaultForOldProjects() throws {
        let s = try JSONDecoder().decode(AudioSettings.self, from: Data(#"{"levelerEnabled":true}"#.utf8))
        XCTAssertTrue(s.limiterEnabled)
        XCTAssertEqual(s.limiterGain, 0)
        XCTAssertEqual(s.limiterCeiling, -1)
        XCTAssertEqual(s.noiseReduction, 0)
        XCTAssertEqual(s.loudnessGuide, .web)
    }

    func testShortTermLoudnessOfSine() {
        let sr = 48_000.0
        let meter = LoudnessMeter(sampleRate: sr)
        let x = (0..<Int(sr * 4)).map { Float(0.1 * sin(2 * .pi * 1000 * Double($0) / sr)) }
        meter.process([x, x])
        XCTAssertEqual(meter.shortTermLoudness ?? 0, meter.integratedLoudness ?? 1, accuracy: 0.2)
    }
}

final class ProjectFileTests: XCTestCase {
    func testOldProjectWithoutSectionsOpensWithEverythingOn() throws {
        let json = #"{"version":1,"sourcePath":"/tmp/a.mov","trimStart":2,"cuts":[],"grade":{"exposure":0.5},"audio":{"noiseReduction":0.4},"titles":[],"export":{}}"#
        let p = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        XCTAssertEqual(p.sourcePath, "/tmp/a.mov")
        XCTAssertEqual(p.trimStart, 2)
        XCTAssertNil(p.trimEnd)
        XCTAssertEqual(p.grade.exposure, 0.5)
        XCTAssertEqual(p.audio.noiseReduction, 0.4)
        XCTAssertEqual(p.sections, SectionSwitches())
    }

    func testProjectRoundTrip() throws {
        var p = Project()
        p.sourcePath = "/Users/me/Movies/Sunday.mov"
        p.trimEnd = 3600
        p.grade.exposure = 0.3
        p.sections.cleanup = false
        p.sections.light = false
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: JSONEncoder.pretty.encode(p)), p)
    }

    func testSwitchedOffSectionsAreNotApplied() {
        var p = Project()
        p.grade.exposure = 1; p.grade.temperature = 20; p.grade.lutPath = "/x.cube"
        p.audio.noiseReduction = 0.5; p.audio.deReverb = 0.3; p.audio.lowCutEnabled = true
        p.audio.presence = 4; p.audio.limiterGain = 6
        p.sections.light = false
        p.sections.lut = false
        p.sections.cleanup = false
        p.sections.dynamics = false
        let g = p.effectiveGrade, a = p.effectiveAudio
        XCTAssertEqual(g.exposure, 0)
        XCTAssertEqual(g.temperature, 20, "Color is still on")
        XCTAssertNil(g.lutPath)
        XCTAssertEqual(a.noiseReduction, 0)
        XCTAssertEqual(a.deReverb, 0)
        XCTAssertFalse(a.lowCutEnabled)
        XCTAssertEqual(a.presence, 4, "Tone is still on")
        XCTAssertFalse(a.limiterEnabled)
        XCTAssertEqual(a.limiterGain, 0)
        // The settings themselves are kept for when the section is switched back on.
        XCTAssertEqual(p.grade.exposure, 1)
        XCTAssertEqual(p.audio.noiseReduction, 0.5)
    }

    func testAllOnMeansUnchanged() {
        var p = Project()
        p.grade.exposure = 0.7
        p.audio.warmth = 2
        XCTAssertEqual(p.effectiveGrade, p.grade)
        XCTAssertEqual(p.effectiveAudio, p.audio)
    }
}

final class UpdateCheckerTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewer("1.0.4", than: "1.0.3"))
        XCTAssertTrue(UpdateChecker.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertTrue(UpdateChecker.isNewer("v1.1", than: "1.0.9"))
        XCTAssertTrue(UpdateChecker.isNewer("2.0.0", than: "1.9.9"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0.3", than: "1.0.3"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0", than: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0.2", than: "1.0.3"))
    }

    func testParsesGitHubRelease() throws {
        let json = #"""
        {"tag_name":"v1.0.3","name":"SermonEdit 1.0.3","body":"## What's new\n- Projects",
         "html_url":"https://github.com/jleveq94/SermonEdit/releases/tag/v1.0.3",
         "published_at":"2026-12-29T20:00:42Z",
         "assets":[{"name":"notes.txt","browser_download_url":"https://example.com/notes.txt"},
                   {"name":"SermonEdit-1.0.3.dmg","browser_download_url":"https://github.com/jleveq94/SermonEdit/releases/download/v1.0.3/SermonEdit-1.0.3.dmg"}]}
        """#
        let r = try UpdateChecker.parse(Data(json.utf8))
        XCTAssertEqual(r.version, "1.0.3")
        XCTAssertEqual(r.dmgName, "SermonEdit-1.0.3.dmg")
        XCTAssertEqual(r.dmgURL?.lastPathComponent, "SermonEdit-1.0.3.dmg")
        XCTAssertNotNil(r.published)
    }

    func testReleaseWithoutDMGFallsBackToPage() throws {
        let json = #"{"tag_name":"v2.0","name":null,"body":null,"html_url":"https://github.com/x/y/releases/tag/v2.0","published_at":null,"assets":[]}"#
        let r = try UpdateChecker.parse(Data(json.utf8))
        XCTAssertEqual(r.version, "2.0")
        XCTAssertNil(r.dmgURL)
        XCTAssertEqual(r.name, "SermonEdit 2.0")
    }
}

final class ExportSizeTests: XCTestCase {
    let uhd = CGSize(width: 3840, height: 2160)
    let hd = CGSize(width: 1920, height: 1080)

    func testResolutionScalesDownButNeverUp() {
        XCTAssertEqual(ExportResolution.hd1080.outputSize(for: uhd), hd)
        XCTAssertEqual(ExportResolution.hd720.outputSize(for: hd), CGSize(width: 1280, height: 720))
        XCTAssertEqual(ExportResolution.uhd2160.outputSize(for: hd), hd, "never upscales")
        XCTAssertEqual(ExportResolution.original.outputSize(for: uhd), uhd)
        // Odd aspect ratios still give even sizes (encoders need them).
        let odd = ExportResolution.hd720.outputSize(for: CGSize(width: 1440, height: 1080))
        XCTAssertEqual(odd.height, 720)
        XCTAssertEqual(Int(odd.width) % 2, 0)
    }

    func testChoicesOnlyOfferSmallerSizes() {
        XCTAssertEqual(ExportResolution.choices(for: hd), [.original, .hd720, .sd540])
        XCTAssertTrue(ExportResolution.choices(for: uhd).contains(.hd1080))
        XCTAssertFalse(ExportResolution.choices(for: uhd).contains(.uhd2160))
    }

    func testSmallFileIsMuchSmallerThanHigh() {
        let small = Exporter.videoBitrate(format: .hevc10, quality: .small, size: hd, fps: 30)
        let high = Exporter.videoBitrate(format: .hevc10, quality: .high, size: hd, fps: 30)
        XCTAssertLessThan(Double(small), Double(high) * 0.4)
        XCTAssertGreaterThan(small, 2_500_000, "still enough for clean 1080p")
        let small720 = Exporter.videoBitrate(format: .hevc10, quality: .small, size: CGSize(width: 1280, height: 720), fps: 30)
        XCTAssertLessThan(small720, small)
    }

    func testFrameRateIsHalvedOnlyWhenAsked() {
        var e = ExportSettings()
        e.limitFrameRate = true
        let sixty = CMTime(value: 1001, timescale: 60000)
        let out = e.output(for: (uhd, 59.94, sixty))
        XCTAssertEqual(out.fps, 29.97, accuracy: 0.01)
        XCTAssertEqual(out.frameDuration.seconds, 2002.0 / 60000, accuracy: 1e-9)
        XCTAssertEqual(e.output(for: (hd, 29.97, CMTime(value: 1001, timescale: 30000))).fps, 29.97, accuracy: 0.01)
        e.limitFrameRate = false
        XCTAssertEqual(e.output(for: (uhd, 59.94, sixty)).fps, 59.94, accuracy: 0.01)
    }

    func testOldProjectsKeepExportingAtFullSize() throws {
        let json = #"{"format":"hevc10","quality":"high","videoLoudness":"web","exportVideo":true,"exportAudioOnly":false,"audioOnlyLoudness":"podcast","audioOnlyFormat":"mp3","mp3Quality":"mono128"}"#
        let e = try JSONDecoder().decode(ExportSettings.self, from: Data(json.utf8))
        XCTAssertEqual(e.resolution, .original)
        XCTAssertFalse(e.limitFrameRate)
        XCTAssertEqual(e.quality, .high)
        // New projects start small for the web.
        XCTAssertEqual(ExportSettings().quality, .small)
        XCTAssertEqual(ExportSettings().resolution, .hd1080)
    }
}

final class OutroTests: XCTestCase {
    func testFadesInAndOutFromBlack() {
        var b = OutroBumper(name: "Logo", imagePath: "/x.png")
        b.duration = 6; b.fadeIn = 1; b.fadeOut = 1.5
        XCTAssertEqual(b.frame(at: 0).opacity, 0, accuracy: 1e-9)
        XCTAssertEqual(b.frame(at: 0.5).opacity, 0.5, accuracy: 1e-9)
        XCTAssertEqual(b.frame(at: 3).opacity, 1, accuracy: 1e-9)
        XCTAssertEqual(b.frame(at: 6).opacity, 0, accuracy: 1e-9)
        XCTAssertEqual(b.frame(at: 5.25).opacity, 0.5, accuracy: 1e-9)
    }

    func testSlowZoomInAndOut() {
        var b = OutroBumper()
        b.duration = 8; b.zoomAmount = 0.2
        b.zoom = .zoomIn
        XCTAssertEqual(b.frame(at: 0).scale, 1, accuracy: 1e-9)
        XCTAssertEqual(b.frame(at: 4).scale, 1.1, accuracy: 1e-9)
        XCTAssertEqual(b.frame(at: 8).scale, 1.2, accuracy: 1e-9)
        // Always moving in one direction.
        var last = 0.0
        for i in 0...80 { let s = b.frame(at: Double(i) / 10).scale; XCTAssertGreaterThanOrEqual(s, last); last = s }
        b.zoom = .zoomOut
        XCTAssertEqual(b.frame(at: 0).scale, 1.2, accuracy: 1e-9)
        XCTAssertEqual(b.frame(at: 8).scale, 1, accuracy: 1e-9)
        b.zoom = .none
        XCTAssertEqual(b.frame(at: 3).scale, 1, accuracy: 1e-9)
    }

    func testLogoFitsAndIsCentred() {
        let frame = CGSize(width: 1920, height: 1080)
        let wide = OutroBumper.logoRect(imageSize: CGSize(width: 4000, height: 1000), in: frame, logoSize: 0.5)
        XCTAssertEqual(wide.width, 1536, accuracy: 0.01, "limited by 80% of the width")
        XCTAssertEqual(wide.midX, 960, accuracy: 0.01)
        XCTAssertEqual(wide.midY, 540, accuracy: 0.01)
        let square = OutroBumper.logoRect(imageSize: CGSize(width: 500, height: 500), in: frame, logoSize: 0.5)
        XCTAssertEqual(square.height, 540, accuracy: 0.01)
    }

    func testProjectsWithAndWithoutOutro() throws {
        var p = Project()
        XCTAssertNil(p.outro)
        p.outro = OutroBumper(name: "Church Logo", imagePath: "/Logos/logo.png")
        p.outro?.zoom = .zoomOut
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))
        XCTAssertEqual(back.outro, p.outro)
        let old = try JSONDecoder().decode(Project.self, from: Data(#"{"sourcePath":"/a.mov"}"#.utf8))
        XCTAssertNil(old.outro)
    }
}

final class ExportProgressTests: XCTestCase {
    private func state() -> ExportState {
        var s = ExportState(isRunning: true, phase: "Starting", progress: 0)
        s.steps = [
            ExportStep(title: "Processing the audio", phases: ["Processing audio"], weight: 0.12),
            ExportStep(title: "Setting the loudness", phases: ["Setting loudness"], weight: 0.04),
            ExportStep(title: "Rendering the video", phases: ["Rendering video", "Finishing"], weight: 0.8, isVideo: true),
            ExportStep(title: "Saving the MP3", phases: ["Saving MP3"], weight: 0.04),
        ]
        return s
    }

    func testOverallProgressNeverJumpsBack() {
        var s = state()
        var last = 0.0
        let reports: [(String, Double)] = [
            ("Processing audio", 0.5), ("Processing audio", 1), ("Setting loudness", 0.3),
            ("Setting loudness", 1), ("Rendering video", 0), ("Rendering video", 0.5),
            ("Rendering video", 1), ("Finishing", 1), ("Saving MP3", 0), ("Saving MP3", 1),
        ]
        for (phase, p) in reports {
            s.update(phase: phase, progress: p)
            XCTAssertGreaterThanOrEqual(s.overall, last - 1e-9, "\(phase) \(p)")
            last = s.overall
        }
        XCTAssertEqual(s.overall, 1, accuracy: 1e-9)
        XCTAssertEqual(s.currentTitle, "Saving the MP3")
    }

    func testSkippedStepCountsAsDone() {
        var s = state()
        s.update(phase: "Processing audio", progress: 1)
        // Loudness needed no change, so the exporter goes straight to the video.
        s.update(phase: "Rendering video", progress: 0.5)
        XCTAssertEqual(s.currentStep, 2)
        XCTAssertEqual(s.overall, 0.16 + 0.4, accuracy: 1e-9)
    }

    func testTimeLeftEstimate() {
        var s = state()
        let start = Date(timeIntervalSince1970: 0)
        s.startedAt = start
        s.update(phase: "Rendering video", progress: 0.5)
        XCTAssertNil(s.remaining(at: start.addingTimeInterval(2)), "too early to tell")
        let left = s.remaining(at: start.addingTimeInterval(56)) ?? -1
        XCTAssertEqual(left, 56 * (1 - s.overall) / s.overall, accuracy: 1e-6)
    }
}

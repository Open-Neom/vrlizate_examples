import AVFoundation
import FlutterMacOS
import Vision

/// Standalone subset of the desktop beacon vision contract. Only derived
/// landmarks and VRlizate tags cross the channel; video stays on the Mac.
final class DockDesktopVisionPlugin: NSObject, FlutterPlugin, FlutterStreamHandler,
  AVCaptureVideoDataOutputSampleBufferDelegate
{
  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = DockDesktopVisionPlugin()
    let name = "vrlizate/desktop_beacon_vision"
    let methods = FlutterMethodChannel(name: name, binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(plugin, channel: methods)
    FlutterEventChannel(name: name + "/frames", binaryMessenger: registrar.messenger)
      .setStreamHandler(plugin)
  }

  // Main thread. Invalidate outstanding permission callbacks and events on stop.
  private var generation: UInt64 = 0
  private var eventSink: FlutterEventSink?

  // Only touched on the serial capture queue, including Vision inference.
  private let queue = DispatchQueue(label: "dev.openneom.dock.vision", qos: .userInitiated)
  private var session: AVCaptureSession?
  private var captureGeneration: UInt64 = 0
  private var lastStartUs: Int64 = 0
  private var frameNumber = 0
  private var recentFiducialFrames = 0

  private func preferredVideoCamera() -> AVCaptureDevice? {
    let external: AVCaptureDevice.DeviceType
    if #available(macOS 14.0, *) {
      external = .external
    } else {
      external = .externalUnknown
    }
    let devices = AVCaptureDevice.DiscoverySession(
      deviceTypes: [external, .builtInWideAngleCamera], mediaType: .video, position: .unspecified
    ).devices
    return devices.first { $0.deviceType == external } ?? devices.first
      ?? AVCaptureDevice.default(for: .video)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "availability":
      result(["supported": preferredVideoCamera() != nil, "engine": "apple_vision_body_hand_v1"])
    case "capabilities":
      let info = ProcessInfo.processInfo
      result([
        "os": "macos", "cpuCores": info.activeProcessorCount,
        "totalRamMb": Int(info.physicalMemory / (1024 * 1024)),
        "thermalLevel": info.thermalState.rawValue, "hasWebcam": preferredVideoCamera() != nil,
      ])
    case "start":
      generation &+= 1
      let token = generation
      switch AVCaptureDevice.authorizationStatus(for: .video) {
      case .authorized:
        start(token, result)
      case .notDetermined:
        AVCaptureDevice.requestAccess(for: .video) { granted in
          DispatchQueue.main.async {
            if granted && self.generation == token {
              self.start(token, result)
            } else {
              result(["started": false])
            }
          }
        }
      default:
        result(["started": false, "reason": "permission_denied"])
      }
    case "stop":
      stop()
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink)
    -> FlutterError?
  {
    eventSink = events
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    eventSink = nil
    stop()
    return nil
  }

  private func stop() {
    generation &+= 1
    queue.async {
      self.session?.stopRunning()
      self.session = nil
    }
  }

  private func start(_ token: UInt64, _ result: @escaping FlutterResult) {
    queue.async {
      self.captureGeneration = token
      let started = self.session?.isRunning == true || self.openSession()
      DispatchQueue.main.async {
        result(["started": started && token == self.generation])
      }
    }
  }

  private func openSession() -> Bool {
    guard let camera = preferredVideoCamera(),
      let input = try? AVCaptureDeviceInput(device: camera)
    else { return false }
    let next = AVCaptureSession()
    guard next.canAddInput(input) else { return false }
    next.addInput(input)
    if next.canSetSessionPreset(.hd1280x720) {
      next.sessionPreset = .hd1280x720
    } else if next.canSetSessionPreset(.vga640x480) {
      next.sessionPreset = .vga640x480
    }
    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: queue)
    guard next.canAddOutput(output) else { return false }
    next.addOutput(output)
    if let connection = output.connection(with: .video), connection.isVideoMirroringSupported {
      connection.automaticallyAdjustsVideoMirroring = false
      connection.isVideoMirrored = false
    }
    next.startRunning()
    guard next.isRunning else { return false }
    frameNumber = 0
    recentFiducialFrames = 0
    session = next
    return true
  }

  private static func nowUs() -> Int64 {
    CMClockGetTime(CMClockGetHostTimeClock()).convertScale(1_000_000, method: .default).value
  }

  private func captureUs(_ sampleBuffer: CMSampleBuffer, fallback: Int64) -> Int64 {
    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
    let clock: CMClock?
    if #available(macOS 12.3, *) {
      clock = session?.synchronizationClock
    } else {
      clock = session?.masterClock
    }
    guard pts.isNumeric, let source = clock else { return fallback }
    let host = CMSyncConvertTime(pts, from: source, to: CMClockGetHostTimeClock())
    guard host.isNumeric else { return fallback }
    let us = host.convertScale(1_000_000, method: .default).value
    return us > 0 && us <= fallback ? us : fallback
  }

  func captureOutput(
    _ output: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from connection: AVCaptureConnection
  ) {
    let startUs = Self.nowUs()
    guard output === session?.outputs.first, startUs - lastStartUs >= 48_000,
      let image = CMSampleBufferGetImageBuffer(sampleBuffer)
    else { return }
    lastStartUs = startUs
    let token = captureGeneration
    let timestampUs = captureUs(sampleBuffer, fallback: startUs)
    let frameWidth = CVPixelBufferGetWidth(image)
    let frameHeight = CVPixelBufferGetHeight(image)
    let heightOverWidth = Double(frameHeight) / Double(max(1, frameWidth))
    frameNumber &+= 1
    let runBarcodes = recentFiducialFrames > 0 || frameNumber % 4 == 0
    let bodyRequest = VNDetectHumanBodyPoseRequest()
    let handRequest = VNDetectHumanHandPoseRequest()
    handRequest.maximumHandCount = 2
    let barcodeRequest = runBarcodes ? VNDetectBarcodesRequest() : nil
    var requests: [VNRequest] = [bodyRequest, handRequest]
    if let barcodeRequest = barcodeRequest {
      barcodeRequest.symbologies = [.qr, .aztec]
      requests.append(barcodeRequest)
    }
    do {
      try VNImageRequestHandler(cvPixelBuffer: image, orientation: .up).perform(requests)
    } catch {
      return
    }
    var payload: [String: Any] = [
      "status": "ok", "timestampMicros": timestampUs, "mirrored": false,
      "frameWidth": frameWidth, "frameHeight": frameHeight,
    ]

    func encodeCorner(_ pt: CGPoint) -> [String: Double] {
      return [
        "u": Double(pt.x),
        "v": Double(1.0 - pt.y),
        "c": 1.0,
      ]
    }

    if let barcodes = barcodeRequest?.results, !barcodes.isEmpty {
      var fiducialTags: [[String: Any]] = []
      for obs in barcodes {
        guard let str = obs.payloadStringValue, !str.isEmpty else { continue }
        if str.lowercased().hasPrefix("vrlizate://tag") {
          fiducialTags.append([
            "payload": str,
            "frameWidth": frameWidth,
            "frameHeight": frameHeight,
            "corners": [
              encodeCorner(obs.topLeft),
              encodeCorner(obs.topRight),
              encodeCorner(obs.bottomRight),
              encodeCorner(obs.bottomLeft),
            ],
          ])
        }
      }
      if !fiducialTags.isEmpty {
        payload["fiducialTags"] = fiducialTags
        recentFiducialFrames = 15
      } else if recentFiducialFrames > 0 {
        recentFiducialFrames -= 1
      }
    } else if runBarcodes && recentFiducialFrames > 0 {
      recentFiducialFrames -= 1
    }

    func encodePoint(_ pt: VNRecognizedPoint?) -> [String: Double]? {
      guard let pt = pt, pt.confidence >= 0.20 else { return nil }
      return [
        "u": Double(pt.location.x),
        "v": Double(1.0 - pt.location.y),
        "c": Double(pt.confidence),
      ]
    }

    var leftWristPt: CGPoint?
    var rightWristPt: CGPoint?

    if let body = bodyRequest.results?.first {
      if let p = try? body.recognizedPoint(.nose), let m = encodePoint(p) {
        payload["nose"] = m
      }
      if let p = try? body.recognizedPoint(.leftEye), let m = encodePoint(p) {
        payload["leftEye"] = m
      }
      if let p = try? body.recognizedPoint(.rightEye), let m = encodePoint(p) {
        payload["rightEye"] = m
      }
      if let p = try? body.recognizedPoint(.leftShoulder), let m = encodePoint(p) {
        payload["leftShoulder"] = m
      }
      if let p = try? body.recognizedPoint(.rightShoulder), let m = encodePoint(p) {
        payload["rightShoulder"] = m
      }
      if let p = try? body.recognizedPoint(.leftElbow), let m = encodePoint(p) {
        payload["leftElbow"] = m
      }
      if let p = try? body.recognizedPoint(.rightElbow), let m = encodePoint(p) {
        payload["rightElbow"] = m
      }
      if let p = try? body.recognizedPoint(.leftWrist), let m = encodePoint(p) {
        payload["leftWrist"] = m
        leftWristPt = p.location
      }
      if let p = try? body.recognizedPoint(.rightWrist), let m = encodePoint(p) {
        payload["rightWrist"] = m
        rightWristPt = p.location
      }
      if let p = try? body.recognizedPoint(.leftHip), let m = encodePoint(p) {
        payload["leftHip"] = m
      }
      if let p = try? body.recognizedPoint(.rightHip), let m = encodePoint(p) {
        payload["rightHip"] = m
      }
    }

    func normDistX(_ a: CGPoint, _ b: CGPoint) -> Double {
      let dx = Double(a.x - b.x)
      let dy = Double(a.y - b.y) * heightOverWidth
      return hypot(dx, dy)
    }

    if let hands = handRequest.results {
      var emitted = Set<String>()
      for hand in hands {
        guard let wrist = try? hand.recognizedPoint(.wrist),
          wrist.confidence >= 0.22
        else { continue }

        let isLeft: Bool
        switch hand.chirality {
        case .left:
          isLeft = true
        case .right:
          isLeft = false
        default:
          if let lw = leftWristPt, let rw = rightWristPt {
            let dl = normDistX(wrist.location, lw)
            let dr = normDistX(wrist.location, rw)
            isLeft = dl <= dr
          } else {
            // Facing an unmirrored webcam, user's anatomical left is on u > 0.5
            isLeft = wrist.location.x >= 0.5
          }
        }

        let prefix = isLeft ? "left" : "right"
        guard emitted.insert(prefix).inserted else { continue }
        if let m = encodePoint(wrist) {
          payload["\(prefix)Wrist"] = m
        }
        let thumbTip = try? hand.recognizedPoint(.thumbTip)
        let indexMCP = try? hand.recognizedPoint(.indexMCP)
        let indexTip = try? hand.recognizedPoint(.indexTip)
        let middleMCP = try? hand.recognizedPoint(.middleMCP)
        let middleTip = try? hand.recognizedPoint(.middleTip)
        let ringMCP = try? hand.recognizedPoint(.ringMCP)
        let ringTip = try? hand.recognizedPoint(.ringTip)
        let littleMCP = try? hand.recognizedPoint(.littleMCP)
        let littleTip = try? hand.recognizedPoint(.littleTip)

        if let m = encodePoint(thumbTip) {
          payload["\(prefix)ThumbTip"] = m
        }
        if let m = encodePoint(indexTip) {
          payload["\(prefix)IndexTip"] = m
        }
        if let m = encodePoint(middleTip) {
          payload["\(prefix)MiddleTip"] = m
        }
        if let m = encodePoint(ringTip) {
          payload["\(prefix)RingTip"] = m
        }
        if let m = encodePoint(littleTip) {
          payload["\(prefix)PinkyTip"] = m
        }

        // Keep occlusions and ambiguous poses unknown. A curled index must
        // be observed, never inferred from a missing tip.
        if let mcp = indexMCP, let pip = try? hand.recognizedPoint(.indexPIP),
          let tip = indexTip, min(wrist.confidence, mcp.confidence, pip.confidence, tip.confidence) >= 0.35
        {
          let dMcp = normDistX(wrist.location, mcp.location)
          let dPip = normDistX(wrist.location, pip.location)
          let dTip = normDistX(wrist.location, tip.location)
          if dMcp >= 0.015 {
            if dTip >= 1.42 * dMcp && dTip > dPip {
              payload["\(prefix)IndexExtended"] = true
            } else if dTip <= 1.18 * dMcp && dTip <= dPip {
              payload["\(prefix)IndexExtended"] = false
            }
          }
        }

        // Anthropometric horizontal-normalized palm scale (~9.4 cm adult palm)
        // for direct AI monocular hand depth even when elbows are clipped!
        var palmSpanNorm: Double = 0.0
        if let mm = middleMCP, mm.confidence >= 0.22 {
          palmSpanNorm = max(palmSpanNorm, normDistX(wrist.location, mm.location))
        }
        if let im = indexMCP, let lm = littleMCP,
          im.confidence >= 0.22, lm.confidence >= 0.22
        {
          palmSpanNorm = max(palmSpanNorm, normDistX(im.location, lm.location) * 1.18)
        }
        if palmSpanNorm > 0.015 && palmSpanNorm < 0.65 {
          payload["\(prefix)PalmSpan"] = palmSpanNorm
        }

        // Scale-invariant 4-finger Pinch strengths normalized by palm span
        // (matching Android MediaPipe HandLandmarker 0.22..0.68 curve).
        if let tt = thumbTip, tt.confidence >= 0.22, palmSpanNorm > 0.015 {
          var pinchStrengths: [String: Double] = [:]
          let tips: [(String, VNRecognizedPoint?)] = [
            ("index", indexTip),
            ("middle", middleTip),
            ("ring", ringTip),
            ("pinky", littleTip),
          ]
          for (name, tip) in tips {
            guard let fp = tip, fp.confidence >= 0.22 else { continue }
            let ratio = normDistX(tt.location, fp.location) / max(0.025, palmSpanNorm)
            let strength = max(0.0, min(1.0, (0.68 - ratio) / (0.68 - 0.22)))
            pinchStrengths[name] = strength
          }
          if !pinchStrengths.isEmpty {
            payload["\(prefix)PinchStrengths"] = pinchStrengths
          }
        }

        // Count extended digits (0..5) for open-palm / vMudra gesture stability
        var extendedCount = 0
        func isExtended(mcp: VNRecognizedPoint?, tip: VNRecognizedPoint?) -> Bool {
          guard let mcp = mcp, let tip = tip,
            mcp.confidence >= 0.22, tip.confidence >= 0.22
          else { return false }
          let dMcp = normDistX(wrist.location, mcp.location)
          let dTip = normDistX(wrist.location, tip.location)
          return dMcp > 0.008 && dTip > dMcp * 1.42
        }
        if isExtended(mcp: indexMCP, tip: indexTip) { extendedCount += 1 }
        if isExtended(mcp: middleMCP, tip: middleTip) { extendedCount += 1 }
        if isExtended(mcp: ringMCP, tip: ringTip) { extendedCount += 1 }
        if isExtended(mcp: littleMCP, tip: littleTip) { extendedCount += 1 }
        if let tt = thumbTip, let lm = littleMCP,
          tt.confidence >= 0.22, lm.confidence >= 0.22,
          palmSpanNorm > 0.015,
          normDistX(tt.location, lm.location) > palmSpanNorm * 0.98
        {
          extendedCount += 1
        }
        payload["\(prefix)ExtendedFingers"] = extendedCount
      }
    }

    payload["inferenceMs"] = Double(Self.nowUs() - startUs) / 1000
    let frame = payload
    DispatchQueue.main.async { [weak self] in
      guard let self = self, self.generation == token, let send = self.eventSink else { return }
      var event = frame
      event["captureAgeUs"] = max(0, Self.nowUs() - timestampUs)
      send(event)
    }
  }
}

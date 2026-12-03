import Foundation
import AVFoundation
import Photos

/// Representa um trecho contínuo do vídeo onde a bola esteve presente (com margem antes/depois).
struct ActiveVideoSegment: Identifiable, Equatable {
    let id = UUID()
    let startSec: Double
    let endSec: Double

    var durationSec: Double { max(0, endSec - startSec) }
}

/// Calcula trechos ativos ("Só onde existe a bola") e exporta vídeo compactado via hardware (AVMutableComposition).
enum VideoClipExporter {
    /// Agrupa timestamps de detecção da bola e quiques em segmentos limpos, mesclando lacunas curtas.
    static func computeActiveSegments(
        ballTimes: [Double],
        bounceTimes: [Double],
        totalDuration: Double,
        paddingBeforeSec: Double = 1.1,
        paddingAfterSec: Double = 1.4,
        mergeGapSec: Double = 2.4
    ) -> [ActiveVideoSegment] {
        guard totalDuration > 0.2 else { return [] }

        // Filtra apenas detecções consistentes (ou quiques confirmados)
        var anchors: [(Double, Double)] = []
        let sortedBalls = ballTimes.sorted()

        // Agrupa pontos de bola próximos em clusters mínimos (>= 3 detecções) para ignorar falsos positivos isolados
        var clusterStart: Double? = nil
        var clusterEnd: Double = 0
        var clusterCount = 0

        for t in sortedBalls {
            if let cs = clusterStart {
                if t - clusterEnd <= 0.65 {
                    clusterEnd = t
                    clusterCount += 1
                } else {
                    if clusterCount >= 3 {
                        anchors.append((max(0, cs - paddingBeforeSec), min(totalDuration, clusterEnd + paddingAfterSec)))
                    }
                    clusterStart = t
                    clusterEnd = t
                    clusterCount = 1
                }
            } else {
                clusterStart = t
                clusterEnd = t
                clusterCount = 1
            }
        }
        if let cs = clusterStart, clusterCount >= 3 {
            anchors.append((max(0, cs - paddingBeforeSec), min(totalDuration, clusterEnd + paddingAfterSec)))
        }

        // Garante que todo quique confirmado esteja sempre incluído com margem generosa
        for bt in bounceTimes {
            anchors.append((max(0, bt - 1.4), min(totalDuration, bt + 1.6)))
        }

        guard !anchors.isEmpty else { return [] }
        anchors.sort { $0.0 < $1.0 }

        var merged: [ActiveVideoSegment] = []
        var curStart = anchors[0].0
        var curEnd = anchors[0].1

        for i in 1..<anchors.count {
            let (s, e) = anchors[i]
            if s <= curEnd + mergeGapSec {
                curEnd = max(curEnd, e)
            } else {
                merged.append(ActiveVideoSegment(startSec: curStart, endSec: curEnd))
                curStart = s
                curEnd = e
            }
        }
        merged.append(ActiveVideoSegment(startSec: curStart, endSec: curEnd))
        return merged
    }

    /// Gera um novo arquivo `.mp4` contendo exclusivamente os segmentos ativos (usando hardware da Apple).
    static func exportFilteredVideo(
        sourceURL: URL,
        segments: [ActiveVideoSegment],
        completion: @escaping (Result<URL, Error>) -> Void
    ) {
        guard !segments.isEmpty else {
            let err = NSError(domain: "TopTraining", code: 1, userInfo: [NSLocalizedDescriptionKey: "Nenhum trecho com bola detectado para exportar."])
            DispatchQueue.main.async { completion(.failure(err)) }
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let asset = AVURLAsset(url: sourceURL)
            guard let srcVideoTrack = asset.tracks(withMediaType: .video).first else {
                let err = NSError(domain: "TopTraining", code: 2, userInfo: [NSLocalizedDescriptionKey: "Faixa de vídeo não encontrada."])
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }

            let composition = AVMutableComposition()
            guard let compVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                let err = NSError(domain: "TopTraining", code: 3, userInfo: [NSLocalizedDescriptionKey: "Não foi possível criar faixa de composição."])
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            compVideoTrack.preferredTransform = srcVideoTrack.preferredTransform

            let srcAudioTrack = asset.tracks(withMediaType: .audio).first
            let compAudioTrack = srcAudioTrack != nil
                ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
                : nil

            var insertAt = CMTime.zero
            for seg in segments {
                let start = CMTime(seconds: seg.startSec, preferredTimescale: 600)
                let dur = CMTime(seconds: seg.durationSec, preferredTimescale: 600)
                guard dur.seconds > 0.05 else { continue }
                let range = CMTimeRange(start: start, duration: dur)
                do {
                    try compVideoTrack.insertTimeRange(range, of: srcVideoTrack, at: insertAt)
                    if let srcAudio = srcAudioTrack, let dstAudio = compAudioTrack {
                        try? dstAudio.insertTimeRange(range, of: srcAudio, at: insertAt)
                    }
                    insertAt = CMTimeAdd(insertAt, dur)
                } catch {
                    continue
                }
            }

            let outURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("TopTraining_Lances_\(Int(Date().timeIntervalSince1970)).mp4")
            try? FileManager.default.removeItem(at: outURL)

            guard let exporter = AVAssetExportSession(asset: composition, presetName: AVAssetExportPreset1920x1080)
                    ?? AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
                let err = NSError(domain: "TopTraining", code: 4, userInfo: [NSLocalizedDescriptionKey: "Exportador indisponível."])
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }

            exporter.outputURL = outURL
            exporter.outputFileType = exporter.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
            exporter.shouldOptimizeForNetworkUse = true

            exporter.exportAsynchronously {
                DispatchQueue.main.async {
                    if exporter.status == .completed {
                        completion(.success(outURL))
                    } else {
                        let err = exporter.error ?? NSError(domain: "TopTraining", code: 5, userInfo: [NSLocalizedDescriptionKey: "Falha ao exportar vídeo filtrado."])
                        completion(.failure(err))
                    }
                }
            }
        }
    }

    /// Salva um vídeo `.mp4` ou `.mov` no Rolo da Câmera (Galeria de Fotos do iPhone).
    static func saveToPhotoLibrary(videoURL: URL, completion: @escaping (Result<Void, Error>) -> Void) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                let err = NSError(domain: "TopTraining", code: 6, userInfo: [NSLocalizedDescriptionKey: "Permissão negada para salvar na Galeria."])
                DispatchQueue.main.async { completion(.failure(err)) }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: videoURL)
            }) { success, error in
                DispatchQueue.main.async {
                    if success {
                        completion(.success(()))
                    } else {
                        completion(.failure(error ?? NSError(domain: "TopTraining", code: 7, userInfo: [NSLocalizedDescriptionKey: "Não foi possível salvar na Galeria."])))
                    }
                }
            }
        }
    }
}

import Foundation
import CoreML

/// Utilitário seguro para leitura de `MLMultiArray` no iOS (suporta FP16 do Neural Engine, FP32 e Double,
/// respeitando `strides` e evitando qualquer crash `EXC_BAD_ACCESS` de ponteiro).
enum CoreMLArrayReader {
    /// Lê um canal 2D específico `(channel, height, width)` de um tensor `(1, C, H, W)`
    /// e retorna o pico subpixel normalizado `(normX, normY, maxConfidence)`.
    static func extractSubpixelPeak(
        from array: MLMultiArray,
        channel: Int,
        height: Int,
        width: Int,
        threshold: Float
    ) -> (x: Double, y: Double, conf: Float)? {
        let strides = array.strides.map { $0.intValue }
        guard strides.count >= 3 else { return nil }

        let cStride: Int
        let yStride: Int
        let xStride: Int
        if strides.count == 4 {
            cStride = strides[1]
            yStride = strides[2]
            xStride = strides[3]
        } else {
            cStride = strides[0]
            yStride = strides[1]
            xStride = strides[2]
        }

        let baseOffset = channel * cStride

        @inline(__always)
        func readValue(at offset: Int) -> Float {
            switch array.dataType {
            case .float16:
                #if arch(arm64)
                let ptr = array.dataPointer.assumingMemoryBound(to: Float16.self)
                return Float(ptr[offset])
                #else
                return array[offset].floatValue
                #endif
            case .float32:
                let ptr = array.dataPointer.assumingMemoryBound(to: Float.self)
                return ptr[offset]
            case .double:
                let ptr = array.dataPointer.assumingMemoryBound(to: Double.self)
                return Float(ptr[offset])
            default:
                return array[offset].floatValue
            }
        }

        var maxVal: Float = -Float.greatestFiniteMagnitude
        var bestX = 0
        var bestY = 0

        for y in 0..<height {
            let rowOff = baseOffset + y * yStride
            for x in 0..<width {
                let v = readValue(at: rowOff + x * xStride)
                if v > maxVal {
                    maxVal = v
                    bestX = x
                    bestY = y
                }
            }
        }

        guard maxVal >= threshold else { return nil }

        // Refinamento subpixel por centro de massa em janela 5×5 ao redor do pico
        var sumW: Double = 0
        var sumX: Double = 0
        var sumY: Double = 0
        for dy in -2...2 {
            let yy = bestY + dy
            guard yy >= 0 && yy < height else { continue }
            let rowOff = baseOffset + yy * yStride
            for dx in -2...2 {
                let xx = bestX + dx
                guard xx >= 0 && xx < width else { continue }
                let val = Double(max(0, readValue(at: rowOff + xx * xStride)))
                sumW += val
                sumX += val * Double(xx)
                sumY += val * Double(yy)
            }
        }

        let refinedX = (sumW > 1e-8 ? sumX / sumW : Double(bestX)) / Double(width)
        let refinedY = (sumW > 1e-8 ? sumY / sumW : Double(bestY)) / Double(height)
        return (refinedX, refinedY, maxVal)
    }

    /// Carrega um `.mlmodelc` já compilado pelo Xcode ou compila `.mlpackage` sob demanda.
    static func loadBundledModel(named name: String, computeUnits: MLComputeUnits = .all) -> MLModel? {
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits

        if let compiledURL = Bundle.main.url(forResource: name, withExtension: "mlmodelc") {
            return try? MLModel(contentsOf: compiledURL, configuration: config)
        }
        if let pkgURL = Bundle.main.url(forResource: name, withExtension: "mlpackage"),
           let compiledURL = try? MLModel.compileModel(at: pkgURL) {
            return try? MLModel(contentsOf: compiledURL, configuration: config)
        }
        return nil
    }
}

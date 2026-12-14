import CommonCrypto
import CryptoKit
import Foundation

enum JMCryptoError: LocalizedError {
    case invalidBase64
    case aesFailed(CCCryptorStatus)

    var errorDescription: String? {
        switch self {
        case .invalidBase64:
            return "接口返回数据 Base64 解码失败"
        case .aesFailed(let status):
            return "接口 AES 解密失败 (code=\(status))"
        }
    }
}

enum JMCrypto {
    static let defaultAppVersion = "2.1.12"
    static let tokenSecret = "185Hcomic3PAPP7R"
    static let scrambleTokenSecret = "18comicAPPContent"
    static let dataSecret = "185Hcomic3PAPP7R"

    static func md5Hex(_ text: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func tokenAndParam(
        timestamp: Int,
        appVersion: String = defaultAppVersion,
        secret: String = tokenSecret
    ) -> (token: String, tokenparam: String) {
        let token = md5Hex("\(timestamp)\(secret)")
        let param = "\(timestamp),\(appVersion)"
        return (token, param)
    }

    /// 对应 jmcomic.JmCryptoTool.decode_resp_data：
    /// 1) Base64 解码
    /// 2) AES-256-ECB 解密，密钥为 UTF-8 编码的 32 字节 MD5 十六进制串
    /// 3) 自动移除 PKCS7 padding
    static func decryptResponseData(
        _ base64String: String,
        timestamp: Int,
        secret: String = dataSecret
    ) throws -> Data {
        let cleaned = base64String
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard let encrypted = Data(base64Encoded: cleaned, options: .ignoreUnknownCharacters) else {
            throw JMCryptoError.invalidBase64
        }

        let keyData = Data(md5Hex("\(timestamp)\(secret)").utf8)
        let bufferSize = encrypted.count + kCCBlockSizeAES128
        var output = Data(count: bufferSize)
        var numBytesDecrypted: size_t = 0

        let status: CCCryptorStatus = output.withUnsafeMutableBytes { outBytes in
            encrypted.withUnsafeBytes { inBytes in
                keyData.withUnsafeBytes { keyBytes in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionECBMode | kCCOptionPKCS7Padding),
                        keyBytes.baseAddress,
                        keyData.count,
                        nil,
                        inBytes.baseAddress,
                        encrypted.count,
                        outBytes.baseAddress,
                        bufferSize,
                        &numBytesDecrypted
                    )
                }
            }
        }

        guard status == kCCSuccess else {
            throw JMCryptoError.aesFailed(status)
        }
        output.removeSubrange(numBytesDecrypted..<output.count)
        return output
    }
}

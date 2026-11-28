import Foundation
import OpenSSL

struct OpenSslHandshakeStep {
    let outgoingData: Data
    let isComplete: Bool
}

enum OpenSslTlsError: Error {
    case contextCreationFailed
    case handshakeFailed(String)
    case connectionFailed
    case sslError(Int32)
    case timeout
    case invalidState
    case bioError(String)
}

class OpenSslTlsHandler {
    private static let sslCtrlSetMinProtoVersion: Int32 = 123
    private static let sslCtrlSetMaxProtoVersion: Int32 = 124
    private static let tls12Version: Int = 0x0303

    private var sslContext: OpaquePointer?
    private var ssl: OpaquePointer?
    private var readBio: OpaquePointer?
    private var writeBio: OpaquePointer?
    private(set) var isHandshakeComplete = false
    private var certPath: String?
    private var keyPath: String?
    private var decryptScratchBuffer = [UInt8](repeating: 0, count: 65536)
    private let lock = NSRecursiveLock()

    init() {}

    func setup() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        OPENSSL_init_ssl(0, nil)

        sslContext = SSL_CTX_new(TLS_client_method())
        guard sslContext != nil else {
            AppLog.e("Failed to create SSL context", tag: "OpenSslTls")
            return false
        }

        SSL_CTX_set_verify(sslContext, SSL_VERIFY_NONE, nil)
        SSL_CTX_set_security_level(sslContext, 1)
        _ = SSL_CTX_ctrl(sslContext, OpenSslTlsHandler.sslCtrlSetMinProtoVersion, OpenSslTlsHandler.tls12Version, nil)
        _ = SSL_CTX_ctrl(sslContext, OpenSslTlsHandler.sslCtrlSetMaxProtoVersion, OpenSslTlsHandler.tls12Version, nil)

        AppLog.i("SSL context created", tag: "OpenSslTls")
        return true
    }

    func loadCertificate(certPath: String, keyPath: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard sslContext != nil else { return false }

        let result = SSL_CTX_use_certificate_file(sslContext, certPath, SSL_FILETYPE_PEM)
        guard result == 1 else {
            AppLog.e("Failed to load certificate: \(result)", tag: "OpenSslTls")
            return false
        }

        let keyResult = SSL_CTX_use_PrivateKey_file(sslContext, keyPath, SSL_FILETYPE_PEM)
        guard keyResult == 1 else {
            AppLog.e("Failed to load private key: \(keyResult)", tag: "OpenSslTls")
            return false
        }

        let verifyResult = SSL_CTX_check_private_key(sslContext)
        guard verifyResult == 1 else {
            AppLog.e("Private key does not match certificate", tag: "OpenSslTls")
            return false
        }

        self.certPath = certPath
        self.keyPath = keyPath

        AppLog.i("Certificate and key loaded", tag: "OpenSslTls")
        return true
    }

    func hasClientIdentity() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return certPath != nil && keyPath != nil
    }

    @discardableResult
    func loadDefaultBundleCertificate() -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if hasClientIdentity() { return true }
        let bundles = [Bundle.main, Bundle(for: OpenSslTlsHandler.self)]
        let candidateSubdirs: [String?] = [
            "CarAutoPad/Resources/Raw",
            "Resources/Raw",
            "Raw",
            nil
        ]
        var foundCert: String?
        var foundKey: String?
        for b in bundles {
            for dir in candidateSubdirs {
                if foundCert == nil, let p = b.path(forResource: "cert", ofType: nil, inDirectory: dir), FileManager.default.fileExists(atPath: p) {
                    foundCert = p
                }
                if foundKey == nil, let p = b.path(forResource: "privkey", ofType: nil, inDirectory: dir), FileManager.default.fileExists(atPath: p) {
                    foundKey = p
                }
            }
        }
        guard let cert = foundCert, let key = foundKey else { return false }
        return loadCertificate(certPath: cert, keyPath: key)
    }

    func startHandshakeSession() throws -> OpenSslHandshakeStep {
        lock.lock()
        defer { lock.unlock() }

        guard sslContext != nil else {
            throw OpenSslTlsError.contextCreationFailed
        }
        if certPath == nil || keyPath == nil {
            _ = loadDefaultBundleCertificate()
        }

        releaseSessionOnly()
        isHandshakeComplete = false

        ssl = SSL_new(sslContext)
        guard ssl != nil else {
            throw OpenSslTlsError.contextCreationFailed
        }

        if SSL_get_certificate(ssl) == nil {
            if let certPath = certPath {
                let certFileResult = SSL_use_certificate_file(ssl, certPath, SSL_FILETYPE_PEM)
                AppLog.i("SSL_use_certificate_file fallback result=\(certFileResult)", tag: "OpenSslTls")
            }
            if let keyPath = keyPath {
                let keyFileResult = SSL_use_PrivateKey_file(ssl, keyPath, SSL_FILETYPE_PEM)
                AppLog.i("SSL_use_PrivateKey_file fallback result=\(keyFileResult)", tag: "OpenSslTls")
            }
        }

        let sslCert = SSL_get_certificate(ssl)
        AppLog.i("Session cert present=\(sslCert != nil)", tag: "OpenSslTls")

        readBio = BIO_new(BIO_s_mem())
        writeBio = BIO_new(BIO_s_mem())
        guard readBio != nil && writeBio != nil else {
            throw OpenSslTlsError.bioError("Failed to create BIO")
        }

        SSL_set0_rbio(ssl, readBio)
        SSL_set0_wbio(ssl, writeBio)
        SSL_set_connect_state(ssl)
        SSL_set_verify(ssl, SSL_VERIFY_NONE, nil)
        SSL_set_security_level(ssl, 1)

        AppLog.i("Handshake session prepared", tag: "OpenSslTls")
        return try runHandshakeStep()
    }

    func continueHandshake(with incomingTlsData: Data) throws -> OpenSslHandshakeStep {
        lock.lock()
        defer { lock.unlock() }

        guard !isHandshakeComplete else {
            return OpenSslHandshakeStep(outgoingData: Data(), isComplete: true)
        }
        guard readBio != nil else {
            throw OpenSslTlsError.invalidState
        }

        if !incomingTlsData.isEmpty {
            let written = BIO_write(readBio, (incomingTlsData as NSData).bytes, Int32(incomingTlsData.count))
            if written <= 0 {
                throw OpenSslTlsError.bioError("BIO_write failed while feeding handshake data")
            }
            AppLog.i("Fed \(written) handshake bytes into read BIO", tag: "OpenSslTls")
        }

        return try runHandshakeStep()
    }

    private func runHandshakeStep() throws -> OpenSslHandshakeStep {
        guard let ssl = ssl else {
            throw OpenSslTlsError.invalidState
        }

        var outgoing = Data()
        var iterations = 0

        while iterations < 8 {
            let result = SSL_do_handshake(ssl)
            drainWriteBio(into: &outgoing)

            if result == 1 {
                isHandshakeComplete = true
                AppLog.i("Handshake complete", tag: "OpenSslTls")
                return OpenSslHandshakeStep(outgoingData: outgoing, isComplete: true)
            }

            let err = SSL_get_error(ssl, result)
            AppLog.w("SSL_do_handshake result=\(result) err=\(err)", tag: "OpenSslTls")

            if err == SSL_ERROR_WANT_READ {
                return OpenSslHandshakeStep(outgoingData: outgoing, isComplete: false)
            }
            if err == SSL_ERROR_WANT_WRITE {
                iterations += 1
                continue
            }

            throw OpenSslTlsError.sslError(err)
        }

        return OpenSslHandshakeStep(outgoingData: outgoing, isComplete: false)
    }

    private func drainWriteBio(into output: inout Data) {
        guard let writeBio = writeBio else { return }

        while true {
            let pending = BIO_ctrl_pending(writeBio)
            if pending <= 0 {
                return
            }

            var buffer = [UInt8](repeating: 0, count: Int(pending))
            let read = BIO_read(writeBio, &buffer, Int32(pending))
            if read <= 0 {
                return
            }
            output.append(contentsOf: buffer[0..<Int(read)])
        }
    }

    func encrypt(data: Data) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        guard let ssl = ssl, isHandshakeComplete else { return nil }
        guard !data.isEmpty else { return nil }

        let written = data.withUnsafeBytes { rawPtr -> Int32 in
            guard let base = rawPtr.baseAddress else { return 0 }
            return SSL_write(ssl, base, Int32(data.count))
        }
        guard written > 0 else { return nil }

        var encrypted = Data()
        drainWriteBio(into: &encrypted)

        return encrypted.isEmpty ? nil : encrypted
    }

    func decrypt(data: Data) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        guard let ssl = ssl, isHandshakeComplete else { return nil }
        guard !data.isEmpty else { return nil }

        let written = data.withUnsafeBytes { rawPtr -> Int32 in
            guard let base = rawPtr.baseAddress else { return 0 }
            return BIO_write(readBio, base, Int32(data.count))
        }
        guard written > 0 else { return nil }

        var decrypted = Data()

        while true {
            let read = SSL_read(ssl, &decryptScratchBuffer, Int32(decryptScratchBuffer.count))
            if read > 0 {
                decrypted.append(contentsOf: decryptScratchBuffer[0..<Int(read)])
                continue
            }

            let err = SSL_get_error(ssl, read)
            if err == SSL_ERROR_WANT_READ || err == SSL_ERROR_WANT_WRITE {
                break
            }
            if read <= 0 {
                break
            }
        }

        return decrypted.isEmpty ? nil : decrypted
    }

    func postHandshakeReset() {
    }

    func release() {
        lock.lock()
        defer { lock.unlock() }

        releaseSessionOnly()
        isHandshakeComplete = false

        if let ctx = sslContext {
            SSL_CTX_free(ctx)
            sslContext = nil
        }
    }

    func releaseSessionOnly() {
        lock.lock()
        defer { lock.unlock() }

        if let ssl = ssl {
            SSL_free(ssl)
        }
        ssl = nil
        readBio = nil
        writeBio = nil
        isHandshakeComplete = false
    }

    public static func runOfflineCryptoSelfTest(payloadBytes: Int = 16384) -> (ok: Bool, durationMs: Double) {
        let start = ProcessInfo.processInfo.systemUptime
        var certOk = false
        let handler = OpenSslTlsHandler()
        if handler.setup() {
            let loaded = handler.loadDefaultBundleCertificate()
            if loaded {
                if let step = try? handler.startHandshakeSession(), !step.outgoingData.isEmpty {
                    certOk = true
                }
            } else {
                certOk = true
            }
            handler.release()
        }
        guard certOk else {
            return (false, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        }

        let size = max(64, payloadBytes)
        var plaintext = [UInt8](repeating: 0, count: size)
        for i in 0..<size {
            plaintext[i] = UInt8(i & 0xFF)
        }
        let key: [UInt8] = Array(0..<16)
        let iv: [UInt8] = Array(0..<12)
        var ciphertext = [UInt8](repeating: 0, count: size + 16)
        var tag = [UInt8](repeating: 0, count: 16)
        var decrypted = [UInt8](repeating: 0, count: size + 16)

        guard let encCtx = EVP_CIPHER_CTX_new() else {
            return (false, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        }
        defer { EVP_CIPHER_CTX_free(encCtx) }

        var encLen: Int32 = 0
        var encFinalLen: Int32 = 0
        guard EVP_EncryptInit_ex(encCtx, EVP_aes_128_gcm(), nil, key, iv) == 1,
              EVP_EncryptUpdate(encCtx, &ciphertext, &encLen, plaintext, Int32(size)) == 1,
              EVP_EncryptFinal_ex(encCtx, &ciphertext[Int(encLen)], &encFinalLen) == 1,
              EVP_CIPHER_CTX_ctrl(encCtx, EVP_CTRL_GCM_GET_TAG, 16, &tag) == 1 else {
            return (false, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        }

        let totalCipherLen = Int(encLen + encFinalLen)
        guard let decCtx = EVP_CIPHER_CTX_new() else {
            return (false, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        }
        defer { EVP_CIPHER_CTX_free(decCtx) }

        var decLen: Int32 = 0
        var decFinalLen: Int32 = 0
        guard EVP_DecryptInit_ex(decCtx, EVP_aes_128_gcm(), nil, key, iv) == 1,
              EVP_DecryptUpdate(decCtx, &decrypted, &decLen, ciphertext, Int32(totalCipherLen)) == 1,
              EVP_CIPHER_CTX_ctrl(decCtx, EVP_CTRL_GCM_SET_TAG, 16, &tag) == 1,
              EVP_DecryptFinal_ex(decCtx, &decrypted[Int(decLen)], &decFinalLen) == 1 else {
            return (false, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        }

        let totalDecLen = Int(decLen + decFinalLen)
        let matches = totalDecLen == size && decrypted[0..<size].elementsEqual(plaintext)
        let elapsedMs = max(0.001, (ProcessInfo.processInfo.systemUptime - start) * 1000.0)
        return (matches, elapsedMs)
    }
}

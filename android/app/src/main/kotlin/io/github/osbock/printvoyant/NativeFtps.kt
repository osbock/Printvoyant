package io.github.osbock.printvoyant

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.bouncycastle.tls.AlertDescription
import org.bouncycastle.tls.CertificateRequest
import org.bouncycastle.tls.DefaultTlsClient
import org.bouncycastle.tls.ProtocolVersion
import org.bouncycastle.tls.TlsAuthentication
import org.bouncycastle.tls.TlsClientProtocol
import org.bouncycastle.tls.TlsCredentials
import org.bouncycastle.tls.TlsFatalAlert
import org.bouncycastle.tls.TlsServerCertificate
import org.bouncycastle.tls.TlsSession
import org.bouncycastle.tls.crypto.impl.bc.BcTlsCrypto
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.concurrent.Executors

/**
 * FTPS for Bambu printers whose server (vsFTPd on the X1C) requires data
 * connections to resume the control connection's TLS session (spec §6.3).
 * Dart's TLS can't resume sessions, and Android's won't resume these: the
 * printer's TLS has no extended master secret, so resuming is "legacy
 * resumption". BouncyCastle's client resumes a given session and can be
 * told to allow that. The certificate is checked against the same pin as
 * MQTT.
 */
class NativeFtps : MethodChannel.MethodCallHandler {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val host = call.argument<String>("host") ?: return result.error("args", "host", null)
        val code = call.argument<String>("code") ?: ""
        val pin = call.argument<String>("pin")
        io.execute {
            try {
                val value: Any = when (call.method) {
                    "list" -> session(host, code, pin) { it.list(call.argument<String>("dir") ?: "/") }
                    "read" -> session(host, code, pin) {
                        it.read(call.argument<String>("path")!!, call.argument<Int>("max") ?: (128 * 1024))
                    }
                    else -> { main.post { result.notImplemented() }; return@execute }
                }
                main.post { result.success(value) }
            } catch (e: Exception) {
                Log.w(TAG, "FTPS ${call.method} failed: $e")
                main.post { result.error("ftps", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun <T> session(host: String, code: String, pin: String?, f: (Session) -> T): T {
        val s = Session(host, code, pin)
        try {
            return f(s)
        } finally {
            s.close()
        }
    }

    private class Client(val pin: String?, val resume: TlsSession?) : DefaultTlsClient(crypto) {
        var session: TlsSession? = null
        var resumed = false

        override fun getSupportedVersions(): Array<ProtocolVersion> = ProtocolVersion.TLSv12.only()
        override fun getSessionToResume(): TlsSession? = resume
        override fun allowLegacyResumption(): Boolean = true

        override fun notifyHandshakeComplete() {
            super.notifyHandshakeComplete()
            session = context.resumableSession
            resumed = context.securityParametersConnection.isResumedSession
        }

        override fun getAuthentication(): TlsAuthentication = object : TlsAuthentication {
            override fun notifyServerCertificate(c: TlsServerCertificate) {
                if (pin.isNullOrEmpty()) return
                val der = c.certificate.getCertificateAt(0).encoded
                val sha = MessageDigest.getInstance("SHA-256").digest(der).joinToString("") { "%02x".format(it) }
                if (sha != pin) throw TlsFatalAlert(AlertDescription.bad_certificate)
            }

            override fun getClientCredentials(r: CertificateRequest): TlsCredentials? = null
        }
    }

    private class Session(val host: String, code: String, val pin: String?) {
        private val raw = Socket().also {
            it.connect(InetSocketAddress(host, PORT), 10000)
            it.soTimeout = 20000
        }
        private val ctlClient = Client(pin, null)
        private val ctl = TlsClientProtocol(raw.getInputStream(), raw.getOutputStream()).also {
            try {
                it.connect(ctlClient)
            } catch (e: TlsFatalAlert) {
                throw Exception(
                    if (e.alertDescription == AlertDescription.bad_certificate) "The printer's certificate changed"
                    else "TLS: $e",
                )
            }
        }
        private val input = BufferedReader(InputStreamReader(ctl.inputStream, Charsets.UTF_8))
        private val out = OutputStreamWriter(ctl.outputStream, Charsets.UTF_8)

        init {
            expect(null, 220)
            val u = command("USER bblp")
            if (u.first == 331) {
                val p = command("PASS $code")
                if (p.first == 530) throw Exception("The printer did not accept the access code for files")
                if (p.first != 230) throw Exception("PASS: ${p.second}")
            }
            expect("PBSZ 0", 200)
            expect("PROT P", 200)
            expect("TYPE I", 200)
        }

        fun list(dir: String): List<String> {
            val (sock, data) = transfer("LIST ${if (dir.startsWith("/")) dir else "/$dir"}")
            val bytes = readUpTo(data.inputStream, Int.MAX_VALUE)
            closeQuietly(data, sock)
            expect(null, 226, 250)
            return String(bytes, Charsets.UTF_8).lines().filter { it.isNotBlank() }
        }

        /** The first [max] bytes of [path] (all of it if smaller). */
        fun read(path: String, max: Int): ByteArray {
            val (sock, data) = transfer("RETR ${if (path.startsWith("/")) path else "/$path"}")
            val bytes = readUpTo(data.inputStream, max)
            closeQuietly(data, sock)
            // After stopping early the server may answer 426; either way this
            // session ends here.
            return bytes
        }

        private fun readUpTo(ins: InputStream, max: Int): ByteArray {
            val buf = ByteArrayOutputStream()
            val chunk = ByteArray(16384)
            while (buf.size() < max) {
                val n = try { ins.read(chunk) } catch (e: java.io.EOFException) { -1 }
                if (n < 0) break
                buf.write(chunk, 0, n)
            }
            return buf.toByteArray()
        }

        private fun transfer(cmd: String): Pair<Socket, TlsClientProtocol> {
            val p = command("PASV")
            if (p.first != 227) throw Exception("PASV: ${p.second}")
            val m = Regex("(\\d+),(\\d+),(\\d+),(\\d+),(\\d+),(\\d+)").find(p.second)
                ?: throw Exception("PASV: ${p.second}")
            val port = m.groupValues[5].toInt() * 256 + m.groupValues[6].toInt()
            val sock = Socket()
            sock.connect(InetSocketAddress(host, port), 10000)
            sock.soTimeout = 20000
            val r = command(cmd)
            if (r.first != 150 && r.first != 125) { sock.close(); throw Exception("$cmd: ${r.second}") }
            val client = Client(pin, ctlClient.session)
            val data = TlsClientProtocol(sock.getInputStream(), sock.getOutputStream())
            data.connect(client)
            Log.d(TAG, "data TLS up, session resumed: ${client.resumed}")
            return Pair(sock, data)
        }

        private fun closeQuietly(data: TlsClientProtocol, sock: Socket) {
            try { data.close() } catch (_: Exception) {}
            try { sock.close() } catch (_: Exception) {}
        }

        private fun command(cmd: String): Pair<Int, String> {
            Log.d(TAG, "> " + if (cmd.startsWith("PASS")) "PASS ***" else cmd)
            out.write(cmd + "\r\n")
            out.flush()
            return reply()
        }

        private fun expect(cmd: String?, vararg codes: Int): Pair<Int, String> {
            val r = if (cmd == null) reply() else command(cmd)
            if (r.first !in codes) throw Exception("${cmd ?: "reply"}: ${r.first} ${r.second}")
            return r
        }

        private fun reply(): Pair<Int, String> {
            val first = input.readLine() ?: throw Exception("FTP connection closed")
            Log.d(TAG, "< $first")
            val code = first.take(3).toIntOrNull() ?: 0
            if (first.length > 3 && first[3] == '-') {
                while (true) {
                    val l = input.readLine() ?: break
                    if (l.startsWith("$code ")) break
                }
            }
            return Pair(code, if (first.length > 4) first.substring(4) else "")
        }

        fun close() {
            try { out.write("QUIT\r\n"); out.flush() } catch (_: Exception) {}
            try { ctl.close() } catch (_: Exception) {}
            try { raw.close() } catch (_: Exception) {}
        }
    }

    companion object {
        const val TAG = "PrintvoyantFtps"
        const val PORT = 990
        const val CHANNEL = "printvoyant/ftps"
        private val crypto = BcTlsCrypto(SecureRandom())
    }
}

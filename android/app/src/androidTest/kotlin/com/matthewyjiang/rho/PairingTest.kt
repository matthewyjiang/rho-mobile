package com.matthewyjiang.rho

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.test.ext.junit.rules.ActivityScenarioRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.matthewyjiang.rho.core.BridgeRefusal
import com.matthewyjiang.rho.core.CertificateProblem
import com.matthewyjiang.rho.core.Client
import com.matthewyjiang.rho.core.ClientEvent
import com.matthewyjiang.rho.core.ConnectionFailure
import com.matthewyjiang.rho.core.ConnectionState
import com.matthewyjiang.rho.core.FakeMachine
import com.matthewyjiang.rho.core.Machine
import com.matthewyjiang.rho.core.pair
import java.io.IOException
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.util.UUID
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLServerSocket
import javax.net.ssl.SSLSocket
import kotlin.concurrent.thread
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/**
 * The Rust core in the running app, through its Kotlin bindings: rho-ui-core's
 * fake daemon behind its fake bridge runs in this process ([FakeMachine], only
 * in a debug build of the core), and the real [Client] reaches it over a
 * socket.
 */
@RunWith(AndroidJUnit4::class)
class PairingTest {
    @get:Rule
    val app = ActivityScenarioRule(MainActivity::class.java)

    /** A one-time code buys a token that connects and lists the sessions. */
    @Test
    fun pairsByCodeAndListsSessions() = runBlocking {
        FakeMachine.start().use { fake ->
            val paired = pair(fake.pairingCode("devbox"), "Pixel", UUID.randomUUID().toString())
            assertEquals("devbox", paired.name)
            assertEquals(listOf("Pixel"), fake.paired().map { it.name })

            Client().use { client ->
                client.connect(Machine("devbox", paired.address, paired.token))
                val rows = client.until { (it as? ClientEvent.SessionsChanged)?.list?.rows?.ifEmpty { null } }
                assertTrue("$rows", rows.any { it.id == "s1" && it.machine == "devbox" })
            }
        }
    }

    /**
     * Android itself checks a `wss://` machine's certificate, and refuses one
     * that no CA it trusts signed: that check is Java code, which the core
     * can't reach unless the app initialized it.
     */
    @Test
    fun androidRefusesAnUntrustedCertificate() = runBlocking {
        selfSignedServer().use { server ->
            Client().use { client ->
                client.connect(Machine("devbox", "wss://127.0.0.1:${server.localPort}/ws", TOKEN))
                val failure = client.until {
                    ((it as? ClientEvent.Connection)?.state as? ConnectionState.Failed)?.failure
                }
                val refusal = (failure as? ConnectionFailure.Refused)?.v1
                val problem = (refusal as? BridgeRefusal.Certificate)?.problem
                assertEquals("$failure", CertificateProblem.UnknownIssuer, problem)
            }
        }
    }

    /** The first of the client's events that [pick] picks. */
    private suspend fun <T : Any> Client.until(pick: (ClientEvent) -> T?): T = withTimeout(120_000) {
        var picked: T? = null
        while (picked == null) picked = pick(nextEvent())
        picked
    }

    /** Answers TLS handshakes on 127.0.0.1 with a certificate it signed itself. */
    private fun selfSignedServer(): SSLServerSocket {
        val alias = "self-signed"
        val spec = KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
            .setDigests(KeyProperties.DIGEST_NONE, KeyProperties.DIGEST_SHA256)
            .build()
        KeyPairGenerator.getInstance(KeyProperties.KEY_ALGORITHM_EC, "AndroidKeyStore").run {
            initialize(spec)
            generateKeyPair()
        }
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val managers = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm())
            .apply { init(keys, null) }
        val context = SSLContext.getInstance("TLS").apply { init(managers.keyManagers, null, null) }
        val server = context.serverSocketFactory.createServerSocket(0) as SSLServerSocket
        thread(isDaemon = true) {
            while (!server.isClosed) {
                try {
                    (server.accept() as SSLSocket).use { it.startHandshake() }
                } catch (_: IOException) {
                    // The client hung up on the certificate, or the test ended.
                }
            }
        }
        return server
    }

    private companion object {
        /** Any well-formed one: the certificate is refused before it is sent. */
        val TOKEN = "rho_daemon_" + "0a".repeat(32)
    }
}

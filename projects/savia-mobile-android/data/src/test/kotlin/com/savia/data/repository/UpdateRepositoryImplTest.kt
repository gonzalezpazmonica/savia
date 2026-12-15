package com.savia.data.repository

import android.content.Context
import com.savia.data.api.SaviaBridgeService
import com.savia.domain.model.AppUpdate
import com.savia.domain.repository.SecurityRepository
import io.mockk.coEvery
import io.mockk.every
import io.mockk.mockk
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files

/**
 * Auditoría externa (P1): el `filename` que manda el servidor no puede escapar de `updates/`.
 */
class UpdateRepositoryImplTest {

    private lateinit var root: File
    private lateinit var cacheDir: File
    private lateinit var victim: File

    @Before
    fun setUp() {
        root = Files.createTempDirectory("update-test").toFile()
        cacheDir = File(root, "cache").apply { mkdirs() }
        victim = File(root, "shared_prefs.xml").apply { writeText("SECRETO") }
    }

    @After
    fun tearDown() {
        root.deleteRecursively()
    }

    private fun repo(checkJson: String = "{}"): UpdateRepositoryImpl {
        val context = mockk<Context>()
        every { context.cacheDir } returns cacheDir
        val security = mockk<SecurityRepository>()
        coEvery { security.getBridgeUrl() } returns "https://bridge.test"
        val client = OkHttpClient.Builder().addInterceptor(Interceptor { chain ->
            Response.Builder()
                .request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
                .body(checkJson.toResponseBody("application/json".toMediaType()))
                .build()
        }).build()
        return UpdateRepositoryImpl(context, client, mockk<SaviaBridgeService>(), security, Json)
    }

    private fun update(filename: String) = AppUpdate(
        version = "9.9.9", versionCode = 99, filename = filename, size = 4L, sha256 = "",
        downloadUrl = "/update/download", releaseNotes = "", minAndroidSdk = 26
    )

    private fun download(r: UpdateRepositoryImpl, filename: String): Throwable? =
        try {
            runBlocking { r.downloadUpdate(update(filename)).toList() }
            null
        } catch (e: Exception) {
            e
        }

    @Test
    fun `filename con traversal no trunca un fichero fuera de updates`() {
        val r = repo("DATOS")
        // root/cache/updates + ../../shared_prefs.xml = root/shared_prefs.xml (la víctima)
        val err = download(r, "../../shared_prefs.xml")
        assertTrue("debe rechazar el nombre con IllegalArgumentException", err is IllegalArgumentException)
        assertEquals("SECRETO", victim.readText())
    }

    @Test
    fun `filename con separador o punto-punto se rechaza`() {
        for (bad in listOf("a/b.apk", "..", "../x.apk", "a\\b.apk", "/abs.apk", "", ".", "x\u0000.apk")) {
            val err = download(repo("DATOS"), bad)
            assertTrue("debe rechazar '$bad' con IllegalArgumentException, fue $err", err is IllegalArgumentException)
        }
    }

    @Test
    fun `filename simple se descarga dentro de updates`() {
        val r = repo("DATOS")
        assertNull(download(r, "savia-mobile-1.apk"))
        assertEquals("DATOS", File(File(cacheDir, "updates"), "savia-mobile-1.apk").readText())
    }

    @Test
    fun `checkForUpdate descarta una actualizacion con filename malicioso`() {
        val json = """{"version":"1","versionCode":5,"filename":"../../shared_prefs/x.xml","size":4}"""
        val result = runBlocking { repo(json).checkForUpdate(1) }
        assertNull(result)
    }

    @Test
    fun `checkForUpdate acepta filename simple`() {
        val json = """{"version":"1","versionCode":5,"filename":"savia.apk","size":4}"""
        val result = runBlocking { repo(json).checkForUpdate(1) }
        assertEquals("savia.apk", result?.filename)
    }
}

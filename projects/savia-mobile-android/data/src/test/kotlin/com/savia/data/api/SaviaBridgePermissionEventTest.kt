package com.savia.data.api

import com.google.common.truth.Truth.assertThat
import com.savia.domain.model.StreamDelta
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Test

class SaviaBridgePermissionEventTest {

    @Test
    fun `a permission event is surfaced and never answered`() = runBlocking {
        MockWebServer().use { server ->
            // tool_input no textual: el evento no puede perderse por eso
            server.enqueue(
                MockResponse().setBody(
                    "data: {\"type\":\"permission_request\",\"request_id\":\"r1\"," +
                        "\"tool_name\":\"Bash\",\"tool_input\":{\"timeout\":5}}\n\n" +
                        "data: {\"type\":\"done\"}\n\n"
                )
            )
            server.start()
            val service = SaviaBridgeService(OkHttpClient(), Json { ignoreUnknownKeys = true })

            val deltas = service.sendMessageStream(
                server.url("/").toString().trimEnd('/'), "t", "hola", "s1"
            ).toList()

            assertThat(deltas).containsExactly(StreamDelta.ApprovalInSpace("Bash"), StreamDelta.Done).inOrder()
            assertThat(server.takeRequest().body.readUtf8()).doesNotContain("interactive")
            assertThat(server.requestCount).isEqualTo(1)
        }
    }
}

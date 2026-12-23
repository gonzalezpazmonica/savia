import { ref } from 'vue'
import { useAuthStore } from '../stores/auth'
import { isTransportAllowed } from '../utils/bridgeAuth'
import i18n from '../locales'
import type { StreamEvent } from '../types/chat'

export function useSSE() {
  const isStreaming = ref(false)
  let activeReader: ReadableStreamDefaultReader<Uint8Array> | null = null

  function baseUrl(): string {
    const auth = useAuthStore()
    const proto = auth.useTls ? 'https' : 'http'
    return `${proto}://${auth.host}:${auth.port}`
  }

  function cancelStream() {
    activeReader?.cancel().catch(() => {})
    activeReader = null
    isStreaming.value = false
  }

  /** Texto para un rechazo HTTP: el puente contesta JSON `{error}`, no SSE. */
  async function rejectionText(res: Response): Promise<string> {
    const message = i18n.global.t('chat.rejected', { status: res.status })
    try {
      const { error } = await res.json()
      return typeof error === 'string' ? `${message}: ${error}` : message
    } catch {
      return message
    }
  }

  async function streamChat(
    message: string,
    sessionId: string,
    onEvent: (ev: StreamEvent) => void
  ) {
    const auth = useAuthStore()
    cancelStream() // Cancel any previous stream
    if (!isTransportAllowed(baseUrl())) return // fallo cerrado: bearer nunca por http remoto
    isStreaming.value = true
    try {
      const res = await fetch(`${baseUrl()}/chat`, {
        method: 'POST',
        credentials: 'include',
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'text/event-stream',
          ...(auth.token ? { 'Authorization': `Bearer ${auth.token}` } : {})
        },
        // Sin `interactive`: el puente responde siempre en un solo turno
        body: JSON.stringify({ message, session_id: sessionId })
      })
      if (!res.ok) { onEvent({ type: 'error', text: await rejectionText(res) }); return }
      if (!res.body) { isStreaming.value = false; return }

      const reader = res.body.getReader()
      activeReader = reader
      const decoder = new TextDecoder()
      let buffer = ''

      let streamDone = false
      while (!streamDone) {
        const { done, value } = await reader.read()
        if (done) break
        buffer += decoder.decode(value, { stream: true })
        const lines = buffer.split('\n')
        buffer = lines.pop() || ''
        for (const line of lines) {
          if (!line.startsWith('data: ')) continue
          try {
            const ev = JSON.parse(line.slice(6)) as StreamEvent
            onEvent(ev)
            if (ev.type === 'done' || ev.type === 'error') { streamDone = true; break }
          } catch { /* skip malformed */ }
        }
      }
      activeReader = null
      reader.cancel().catch(() => {})
    } catch (err) {
      onEvent({ type: 'error', text: String(err) })
    } finally {
      activeReader = null
      isStreaming.value = false
    }
  }

  async function sendPermission(requestId: string, granted: boolean) {
    const auth = useAuthStore()
    if (!isTransportAllowed(baseUrl())) return
    try {
      await fetch(`${baseUrl()}/chat/permission`, {
        method: 'POST',
        credentials: 'include',
        headers: {
          'Content-Type': 'application/json',
          ...(auth.token ? { 'Authorization': `Bearer ${auth.token}` } : {})
        },
        body: JSON.stringify({ request_id: requestId, granted })
      })
    } catch { /* silent */ }
  }

  return { isStreaming, streamChat, sendPermission, cancelStream }
}

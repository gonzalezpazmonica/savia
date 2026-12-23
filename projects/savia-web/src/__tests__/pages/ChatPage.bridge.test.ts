/**
 * Canal entre Savia Web y el puente: la página real con el `useSSE` real, y el
 * puente sustituido por respuestas con su mismo formato (scripts/savia-bridge.py).
 */
import { describe, it, expect, vi, beforeEach } from 'vitest'
import { mount, flushPromises } from '@vue/test-utils'
import { setActivePinia, createPinia } from 'pinia'
import { useChatStore } from '../../stores/chat'

const mockFetch = vi.fn()
vi.stubGlobal('fetch', mockFetch)

const { default: ChatPage } = await import('../../pages/ChatPage.vue')

function sse(...events: object[]) {
  return new Response(events.map(e => `data: ${JSON.stringify(e)}\n\n`).join(''), {
    status: 200,
    headers: { 'Content-Type': 'text/event-stream' },
  })
}

async function sendMessage() {
  const wrapper = mount(ChatPage)
  await wrapper.find('input').setValue('hola')
  await wrapper.find('form.input-bar').trigger('submit')
  await flushPromises()
  return wrapper
}

describe('ChatPage contra el puente', () => {
  beforeEach(() => {
    setActivePinia(createPinia())
    mockFetch.mockReset()
    localStorage.clear()
  })

  it('muestra el nombre de la herramienta que manda el puente', async () => {
    mockFetch.mockResolvedValueOnce(
      sse({ type: 'tool_use', text: 'Using tool: Read', tool: 'Read', tool_id: 't1' }),
    )
    await sendMessage()
    expect(useChatStore().toolActivity).toEqual(['📄 Reading'])
  })

  it('no pide el modo interactivo, que el puente no sirve', async () => {
    mockFetch.mockResolvedValueOnce(sse({ type: 'done' }))
    await sendMessage()
    const body = JSON.parse(mockFetch.mock.calls[0][1].body)
    expect(body).not.toHaveProperty('interactive')
  })

  it('un rechazo HTTP se ve como error y no deja el chat mudo', async () => {
    mockFetch.mockResolvedValueOnce(
      new Response(
        JSON.stringify({
          error: 'Interactive permission relay is unsupported for selected adapter',
          status: 'NOT_VERIFIED',
        }),
        { status: 501, headers: { 'Content-Type': 'application/json' } },
      ),
    )
    const wrapper = await sendMessage()
    const reply = useChatStore().messages.slice(-1)[0]
    expect(reply.role).toBe('assistant')
    expect(reply.content).toContain('501')
    expect(reply.content).toContain('unsupported for selected adapter')
    expect(reply.isStreaming).toBe(false)
    expect(wrapper.text()).toContain('501')
  })

  it('un rechazo sin cuerpo JSON también se ve', async () => {
    mockFetch.mockResolvedValueOnce(new Response('<html>bad gateway</html>', { status: 502 }))
    await sendMessage()
    const reply = useChatStore().messages.slice(-1)[0]
    expect(reply.content).toContain('502')
    expect(reply.content).not.toContain('<html>')
    expect(reply.isStreaming).toBe(false)
  })

  it('un permiso que llega avisa de que se aprueba en Space, sin botones', async () => {
    mockFetch.mockResolvedValueOnce(
      sse({ type: 'permission_request', request_id: 'r1', tool_name: 'Bash' }, { type: 'done' }),
    )
    const wrapper = await sendMessage()
    const notice = wrapper.find('.approval-notice[role="alert"]')
    expect(notice.text()).toContain('Bash')
    expect(notice.text()).toContain('Savia Space')
    expect(notice.find('button').exists()).toBe(false)
    expect(mockFetch).toHaveBeenCalledTimes(1)
  })

  it('el aviso sale también si el evento no nombra la herramienta', async () => {
    mockFetch.mockResolvedValueOnce(sse({ type: 'permission_request' }, { type: 'done' }))
    const wrapper = await sendMessage()
    expect(wrapper.find('.approval-notice').text()).toContain('Savia Space')
  })
})

export interface ChatMessage {
  id: string
  role: 'user' | 'assistant' | 'system'
  content: string
  timestamp: number
  isStreaming: boolean
}

export type StreamEventType =
  | 'text'
  | 'start'
  | 'done'
  | 'error'
  | 'tool_use'
  | 'permission_request'

export interface StreamEvent {
  type: StreamEventType
  text: string
  messageId?: string
  model?: string
  /** Nombre de la herramienta en `tool_use`, tal como lo manda el puente. */
  tool?: string
  /** Solo en `permission_request`: aquí no se responde, se avisa. */
  tool_name?: string
}

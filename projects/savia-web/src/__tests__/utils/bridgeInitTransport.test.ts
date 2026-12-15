// P2 PR 1808: bridgeInit es transporte común; el bearer no sale por http remoto.
import { describe, it, expect } from 'vitest'
import { bridgeInit } from '../../utils/bridgeAuth'

const TOKEN = 'secret-token-abc'

function auth(init: RequestInit): string | undefined {
  return (init.headers as Record<string, string>).Authorization
}

describe('bridgeInit y transporte', () => {
  it.each([
    'http://remoto.example:8922',
    'http://203.0.113.5:8922',
    'ftp://localhost',
    'no es una url',
  ])('sin Authorization hacia %s', (url) => {
    expect(auth(bridgeInit(TOKEN, url))).toBeUndefined()
  })

  it.each([
    'https://remoto.example:8922',
    'http://localhost:8922',
    'http://127.0.0.1:8922',
  ])('con Authorization hacia %s', (url) => {
    expect(auth(bridgeInit(TOKEN, url))).toBe(`Bearer ${TOKEN}`)
  })

  it('conserva init y credentials', () => {
    const i = bridgeInit(TOKEN, 'http://remoto.example', { method: 'POST' })
    expect(i.method).toBe('POST')
    expect(i.credentials).toBe('include')
  })
})

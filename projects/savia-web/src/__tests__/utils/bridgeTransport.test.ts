// Auditoría externa (P1): el token maestro no puede viajar por http:// a un
// Bridge remoto. https obligatorio salvo loopback (127.0.0.0/8, ::1, localhost).
import { describe, it, expect } from 'vitest'
import { isTransportAllowed } from '../../utils/bridgeAuth'

describe('isTransportAllowed', () => {
  it.each([
    'https://bridge.example.org:8922',
    'https://localhost:8922',
    'http://localhost:8922',
    'http://LOCALHOST:8922',
    'http://127.0.0.1:8922',
    'http://127.12.3.4:8922',
    'http://[::1]:8922',
  ])('permite %s', (url) => {
    expect(isTransportAllowed(url)).toBe(true)
  })

  it.each([
    'http://bridge.example.org:8922',
    'http://203.0.113.10:8922',
    'http://198.51.100.7',
    'http://localhost.evil.example',
    'http://127.0.0.1.evil.example',
    'http://128.0.0.1',
    'ftp://localhost',
    'bridge.example.org',
    '',
  ])('rechaza %s', (url) => {
    expect(isTransportAllowed(url)).toBe(false)
  })
})

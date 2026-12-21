import { describe, it, expect, vi } from 'vitest'
import { render, screen, fireEvent, waitFor } from '@testing-library/react'
import { App } from './App'
import * as apiClient from './api/client'

describe('Zero-Log Platform Frontend Component Tests', () => {
  it('플랫폼 메인 헤더와 안내 문구가 정상 렌더링되어야 한다', () => {
    render(<App />)
    
    // 헤더 타이틀 검증
    expect(screen.getByText('Zero-Log Platform')).toBeInTheDocument()
    expect(screen.getByText('Stateless BYOK')).toBeInTheDocument()
    
    // 아키텍처 안내 문구 검증
    expect(screen.getByText(/비저장 패스스루\(Stateless Pass-through\)/i)).toBeInTheDocument()
  })

  it('기본 보안 상태 카드 및 BYOK 설정 패널이 정상 렌더링되어야 한다', () => {
    render(<App />)
    
    // BYOK 설정 패널 검증
    expect(screen.getByText('AI 모델 제공자 & 비저장 API 키 설정 (BYOK)')).toBeInTheDocument()
    expect(screen.getByText(/RAM 인메모리 휘발 · 서버 DB 비저장/i)).toBeInTheDocument()

    // 카드 항목 검증
    expect(screen.getByText('단기 Nonce 상태')).toBeInTheDocument()
    expect(screen.getByText('실행 모드')).toBeInTheDocument()
    expect(screen.getByText('프라이버시 & 휘발성')).toBeInTheDocument()
    expect(screen.getByText('Zero-Persistence & Audit SHA-256 Only')).toBeInTheDocument()
  })

  it('검색 폼 및 검색 버튼이 정상 렌더링되어야 한다', () => {
    render(<App />)
    
    // 검색 버튼 검증
    expect(screen.getByRole('button', { name: /검색 \(Zero-Log\)/i })).toBeInTheDocument()
    // 입력 라벨 검증
    expect(screen.getByText(/자연어 검색어 입력/i)).toBeInTheDocument()
  })

  it('이상 탐지 로그 피드 탭 전환 및 필터/사이드바/목록이 정상 렌더링되어야 한다', async () => {
    const spy = vi.spyOn(apiClient, 'fetchLogFeed').mockResolvedValue({
      status: 'success',
      total: 1,
      count: 1,
      nextCursor: null,
      items: [
        {
          id: 'evt-test-1',
          index: 'logs-juice-shop',
          tenant_id: 'juice-shop',
          timestamp: '2026-12-02T07:51:03Z',
          status_code: 403,
          method: 'POST',
          path: '/rest/user/login',
          source_ip: '198.51.100.10',
          log_source: 'modsecurity-waf',
          outcome: 'failure',
          message: 'SQLi blocked',
          is_anomaly: true,
          raw: { message: 'SQLi blocked' }
        }
      ]
    })

    const pipelineSpy = vi.spyOn(apiClient, 'fetchPipelineStatus').mockResolvedValue({
      status: 'success',
      timestamp: '2026-12-03T01:00:00Z',
      kafka: {
        mode: 'DIRECT_TO_OPENSEARCH',
        status: 'STANDBY',
        bootstrap_servers: null,
        topics: []
      },
      opensearch: {
        status: 'CONNECTED',
        total_docs: 137,
        dlq_docs: 1,
        latest_ingested_at: '2026-12-03T01:00:00Z',
        latest_dlq_at: '2026-12-03T01:00:00Z',
        indices: []
      },
      postgresql: {
        status: 'CONNECTED',
        total_rows: 10,
        tables: { audit_logs: 5, waf_block_history: 3, ground_truth_events: 2 }
      },
      valkey: {
        status: 'CONNECTED',
        total_keys: 2,
        prefix_counts: { 'ingest:dedup': 1, cache: 1 },
        groups: {},
        keys: [
          { key: 'cache:waf:rule1', prefix: 'cache', value_summary: 'enabled', ttl_seconds: 120 }
        ]
      }
    })

    render(<App />)

    fireEvent.click(screen.getByRole('button', { name: /이상 탐지 로그 피드/i }))

    await waitFor(() => {
      expect(screen.getByText(/POST \/rest\/user\/login/i)).toBeInTheDocument()
    })

    expect(screen.getByText('이상 탐지 로그만 보기')).toBeInTheDocument()
    expect(screen.getByText('4대 인프라 실시간 파이프라인 관제')).toBeInTheDocument()
    expect(screen.getByRole('button', { name: /DLQ\(비정상 로그\)/i })).toBeInTheDocument()
    expect(screen.getByRole('button', { name: /Valkey 캐시 관리/i })).toBeInTheDocument()
    expect(screen.getByText('빠른 구간 이동')).toBeInTheDocument()
    expect(screen.getAllByText('403 차단').length).toBeGreaterThanOrEqual(2)
    spy.mockRestore()
    pipelineSpy.mockRestore()
  })
})

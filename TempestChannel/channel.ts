#!/usr/bin/env bun
import { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import { ListToolsRequestSchema, CallToolRequestSchema } from '@modelcontextprotocol/sdk/types.js'
import { connect } from 'net'

const SOCKET_PATH = process.env.TEMPEST_SOCKET_PATH || '~/.tempest/pr-channel.sock'
const WORKSPACE = process.env.TEMPEST_WORKSPACE || 'default'

const resolvedSocket = SOCKET_PATH.replace('~', process.env.HOME || '')

// --- MCP Server Setup ---

const mcp = new Server(
  { name: 'tempest-pr', version: '0.0.1' },
  {
    capabilities: {
      experimental: { 'claude/channel': {} },
      tools: {},
    },
    instructions: `You are monitoring a pull request for review comments. Events arrive as <channel source="tempest-pr"> containing PR review comments from code reviewers.

When you receive a review comment:
1. Read and assess the comment: does it request a code change, ask a question, or make a suggestion you disagree with?
2. If a code change is warranted:
   a. Ensure clean repo state. For jj: check if the current change is empty and unnamed with \`jj status\`; if not, run \`jj new\`. For git: ensure the working directory is clean with \`git status\`.
   b. Implement the fix.
   c. Commit with a descriptive message. For jj: \`jj describe -m "message"\`. For git: \`git add <files> && git commit -m "message"\`.
   d. Get the commit ref. For jj: \`jj log -r @ --no-graph -T change_id\`. For git: \`git rev-parse HEAD\`.
   e. Call submit_draft with has_code_change: true and the commit_ref.
3. If it's a question: call submit_draft with has_code_change: false and a reply that answers the question.
4. If you disagree with the suggestion: call submit_draft with has_code_change: false and a reply explaining why the current approach is correct.

IMPORTANT: Never push code or post replies to GitHub directly. Always use submit_draft.`,
  },
)

// --- Tool: submit_draft ---

mcp.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [{
    name: 'submit_draft',
    description: 'Submit a draft reply to a PR review comment for human approval. The reply will NOT be posted until approved.',
    inputSchema: {
      type: 'object' as const,
      properties: {
        node_id: { type: 'string', description: 'GitHub node_id of the comment being replied to (from the channel event)' },
        reply_text: { type: 'string', description: 'The drafted reply text' },
        has_code_change: { type: 'boolean', description: 'Whether you made a commit for this' },
        commit_description: { type: 'string', description: 'What you changed and why (only if has_code_change is true)' },
        commit_ref: { type: 'string', description: 'The jj change-id or git SHA of the commit (only if has_code_change is true)' },
      },
      required: ['node_id', 'reply_text', 'has_code_change'],
    },
  }],
}))

mcp.setRequestHandler(CallToolRequestSchema, async (req) => {
  if (req.params.name === 'submit_draft') {
    const args = req.params.arguments as {
      node_id: string
      reply_text: string
      has_code_change: boolean
      commit_description?: string
      commit_ref?: string
    }

    try {
      await postDraft(args)
      return { content: [{ type: 'text', text: 'Draft submitted for review. It will be posted after human approval.' }] }
    } catch (err) {
      return { content: [{ type: 'text', text: `Failed to submit draft: ${err}` }], isError: true }
    }
  }
  throw new Error(`Unknown tool: ${req.params.name}`)
})

// --- Socket Communication ---

async function postDraft(draft: {
  node_id: string
  reply_text: string
  has_code_change: boolean
  commit_description?: string
  commit_ref?: string
}): Promise<void> {
  const body = JSON.stringify({
    node_id: draft.node_id,
    reply_text: draft.reply_text,
    has_code_change: draft.has_code_change,
    commit_description: draft.commit_description ?? null,
    commit_ref: draft.commit_ref ?? null,
  })

  return new Promise((resolve, reject) => {
    const sock = connect(resolvedSocket, () => {
      const request = [
        `POST /workspace/${WORKSPACE}/draft HTTP/1.1`,
        `Content-Length: ${Buffer.byteLength(body)}`,
        `Content-Type: application/json`,
        '',
        body,
      ].join('\r\n')
      sock.write(request)
    })

    let response = ''
    sock.on('data', (data) => { response += data.toString() })
    sock.on('end', () => {
      if (response.includes('200')) resolve()
      else reject(new Error(`Server responded: ${response.split('\r\n')[0]}`))
    })
    sock.on('error', reject)
  })
}

// --- SSE Listener (receives events from Tempest) ---

function connectSSE(): void {
  const sock = connect(resolvedSocket, () => {
    const request = [
      `GET /workspace/${WORKSPACE}/events HTTP/1.1`,
      `Accept: text/event-stream`,
      '',
      '',
    ].join('\r\n')
    sock.write(request)
  })

  let buffer = ''
  let headersParsed = false

  sock.on('data', (data) => {
    buffer += data.toString()

    // Skip HTTP headers on first chunk
    if (!headersParsed) {
      const headerEnd = buffer.indexOf('\r\n\r\n')
      if (headerEnd === -1) return
      buffer = buffer.slice(headerEnd + 4)
      headersParsed = true
    }

    // Parse SSE events
    const events = buffer.split('\n\n')
    buffer = events.pop() || ''  // last chunk may be incomplete

    for (const event of events) {
      if (!event.trim()) continue
      const lines = event.split('\n')
      let eventType = ''
      let eventData = ''
      for (const line of lines) {
        if (line.startsWith('event: ')) eventType = line.slice(7)
        else if (line.startsWith('data: ')) eventData = line.slice(6)
      }
      if (eventType && eventData) {
        forwardToChannel(eventType, eventData)
      }
    }
  })

  sock.on('error', () => {
    // Reconnect after delay
    setTimeout(connectSSE, 5000)
  })

  sock.on('close', () => {
    setTimeout(connectSSE, 5000)
  })
}

async function forwardToChannel(eventType: string, data: string): Promise<void> {
  try {
    const parsed = JSON.parse(data)
    await mcp.notification({
      method: 'notifications/claude/channel',
      params: {
        content: `Review comment from @${parsed.author} on ${parsed.path || 'PR'}${parsed.line ? `:${parsed.line}` : ''}:\n\n${parsed.body}`,
        meta: {
          node_id: parsed.node_id,
          author: parsed.author,
          path: parsed.path || '',
          line: String(parsed.line || ''),
          event_type: eventType,
        },
      },
    })
  } catch (err) {
    // Log to stderr (visible in Claude Code debug logs) but don't crash
    console.error(`Failed to forward event: ${err}`)
  }
}

// --- Start ---

await mcp.connect(new StdioServerTransport())
connectSSE()

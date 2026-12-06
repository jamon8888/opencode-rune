const origin = "http://127.0.0.1:18787"
const raw = "Jean Dupont"

async function post(path, token, body) {
  const response = await fetch(`${origin}${path}`, {
    method: "POST",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(30_000),
  })
  return { status: response.status, body: response.ok ? await response.json() : null }
}

try {
  const first = await post("/v1/pii/redact", process.env.PROCESS_TOKEN, { text: raw })
  const second = await post("/v1/pii/redact", process.env.PROCESS_TOKEN, { text: raw })
  const firstText = first.body?.redacted_text
  const secondText = second.body?.redacted_text
  const person = typeof firstText === "string" ? firstText.match(/\[(?:PERSON|FULLNAME):k1:[A-Z2-7]+\]/)?.[0] : null
  let deniedStatus = 0
  let revealMatches = false
  let exact = false
  if (person) {
    const denied = await fetch(`${origin}/v1/pii/reveal`, {
      method: "POST",
      headers: { authorization: `Bearer ${process.env.PROCESS_TOKEN}`, "content-type": "application/json" },
      body: JSON.stringify({ token: person }),
      signal: AbortSignal.timeout(30_000),
      redirect: "error",
    })
    deniedStatus = denied.status
    const revealed = await post("/v1/pii/reveal", process.env.REVEAL_TOKEN, { token: person })
    revealMatches = revealed.body?.plaintext?.trim().toLocaleLowerCase("fr-FR") === raw.toLocaleLowerCase("fr-FR")
    exact = revealed.body?.plaintext?.trim() === raw
  }
  process.stdout.write(JSON.stringify({
    redactStatuses: [first.status, second.status],
    rawSuppressed: typeof firstText === "string" && !firstText.includes(raw),
    stableAlias: typeof firstText === "string" && firstText === secondText,
    aliasFound: Boolean(person),
    relayRevealStatus: deniedStatus,
    localRevealMatches: revealMatches,
    exactCasePreserved: exact,
  }) + "\n")
} catch (error) {
  process.stdout.write(JSON.stringify({ probeError: error.name || "Error" }) + "\n")
}

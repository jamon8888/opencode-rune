const origin = "http://127.0.0.1:18787"
const raw = "Jean Dupont"

async function post(path, token, body) {
  const response = await fetch(`${origin}${path}`, {
    method: "POST",
    headers: { authorization: `Bearer ${token}`, "content-type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(30_000),
  })
  if (!response.ok) throw new Error(`hacienda-${path}-status-${response.status}`)
  return response.json()
}

const first = await post("/v1/pii/redact", process.env.PROCESS_TOKEN, { text: raw })
const second = await post("/v1/pii/redact", process.env.PROCESS_TOKEN, { text: raw })
if (typeof first.redacted_text !== "string" || first.redacted_text.includes(raw)) throw new Error("raw-pii-remains")
if (second.redacted_text !== first.redacted_text) throw new Error("pseudonym-not-stable")
const person = first.redacted_text.match(/\[(?:PERSON|FULLNAME):k1:[A-Z2-7]+\]/)?.[0]
if (!person) throw new Error("person-token-missing")
const denied = await fetch(`${origin}/v1/pii/reveal`, {
  method: "POST",
  headers: { authorization: `Bearer ${process.env.PROCESS_TOKEN}`, "content-type": "application/json" },
  body: JSON.stringify({ token: person }),
})
if (denied.status !== 403) throw new Error("relay-reveal-capability-not-denied")
const revealed = await post("/v1/pii/reveal", process.env.REVEAL_TOKEN, { token: person })
if (revealed.plaintext?.trim().toLocaleLowerCase("fr-FR") !== raw.toLocaleLowerCase("fr-FR")) throw new Error("reveal-value-mismatch")
const exact = revealed.plaintext.trim() === raw
process.stdout.write(`stable_alias=1 relay_reveal_denied=1 local_reveal=1 exact_case_preserved=${Number(exact)} raw_output_suppressed=1\n`)

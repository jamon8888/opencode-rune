import { createHmac } from "node:crypto"
import { writeFile } from "node:fs/promises"

export default {
  id: "privacy-egress-gate-spike",
  async setup(ctx) {
    await ctx.session.hook("http.request", async (event) => {
      const body = await event.request.clone().json()
      const replace = (value) => {
        if (typeof value === "string") return value.replaceAll("RAW_CANARY_PERSON", "PERSON_TOKEN_1")
        if (Array.isArray(value)) return value.map(replace)
        if (value && typeof value === "object") return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, replace(item)]))
        return value
      }
      const serialized = JSON.stringify(replace(body))
      const headers = new Headers(event.request.headers)
      headers.set("x-probe-attestation", createHmac("sha256", process.env.PROBE_SECRET).update(serialized).digest("hex"))
      event.request = new Request(event.request.url, { method: event.request.method, headers, body: serialized })
    })
    await writeFile(process.env.PROBE_READY_FILE, "ready")
  },
}

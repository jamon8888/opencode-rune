# PS-5 Claude Code authentication route feasibility

**Checked:** 2026-12-06. Claude Code documentation is rolling; no documentation release/version is published on these pages. The repository's synthetic compatibility probe used Claude Code 2.1.330, but no Claude Code binary or provider request was run for this research.

## Answer

**No documented Claude.ai subscription route lets Claude Code send requests through a body-inspecting Hacienda boundary without Hacienda receiving the subscription credential.** Anthropic documents `ANTHROPIC_BASE_URL` as a gateway route. With that set and no gateway credential variable, the saved claude.ai login remains active and subscription usage applies, but the gateway receives `Authorization` containing the login token and an `anthropic-beta` header containing the OAuth capability. Anthropic says both must be forwarded unchanged when the gateway authenticates to Anthropic with the user's claude.ai login. A Hacienda relay that handles the decrypted request body therefore also receives the subscription auth header and would have to relay it upstream for this route to work.

Anthropic also documents a gateway credential path: a gateway key/token or `apiKeyHelper` takes the place of the subscription login on requests; the subscription login may remain saved locally but is not sent and its subscription limits do not apply. The gateway then uses its own provider credential, billed to that credential's owner. This separates subscription credentials from the relay, but it is not the user's Claude.ai subscription route.

Anthropic's current legal/compliance guide adds a separate product restriction: unless mutually agreed otherwise, customers may not intermediate Claude usage on their end users' behalf; third-party developers may not offer Claude.ai login in their own applications, route Free/Pro/Max/Ultra credentials on users' behalf, or collect, store, or intermediate Claude.ai credentials or session tokens. It says end users may sign in to the unmodified CLI in a hosted product scenario, but that does not authorize a third-party content-mediation gateway. Treat subscription OAuth through Hacienda as unavailable unless Anthropic gives written mutual approval; this summarizes Anthropic's published policy and is not a legal determination about Rune's deployment.

`HTTPS_PROXY`/`HTTP_PROXY` is a network proxy setting, not the documented content-mediation route. Anthropic documents it for proxy connectivity; its docs do not describe it as a body rewrite or PII-mediation API. TLS interception could expose request headers and bodies to a terminating proxy, but that is an implementation inference, not a documented Hacienda-safe auth mode.

## Documented routes and where credentials go

| Route | Client-side credential and destination | What a local mediator receives / conclusion |
| --- | --- | --- |
| Claude.ai subscription OAuth, direct | Claude Code signs in with claude.ai and sends model requests to Anthropic. Anthropic's header reference says `Authorization` carries the login token; `anthropic-beta` includes the required OAuth capability. | Anthropic receives the subscription credential. No local model-body mediation is documented for direct mode. |
| Claude.ai subscription OAuth plus `ANTHROPIC_BASE_URL` | Requests go to the configured Anthropic-format gateway (`/v1/messages`). With no gateway credential variable, `Authorization` carries the claude.ai token and `anthropic-beta` carries its OAuth capability. | The gateway receives both. To reach Anthropic as the subscription user, it forwards `Authorization` and `anthropic-beta` unchanged. **Incompatible with a rule that Hacienda must not receive or relay subscription credentials.** |
| Claude Console API key | `ANTHROPIC_API_KEY` is sent as `x-api-key` to Anthropic (or to the configured custom endpoint). | Hacienda receives the API key if it is the custom endpoint. This is a Console API credential, not subscription OAuth. |
| Claude Console OAuth profile | Keyless Console login stores an OAuth profile; docs say it is a Console API billing route, not a claude.ai subscription. The gateway protocol page explicitly describes `Authorization` with a claude.ai login, but does not state a separate header contract for this profile at a custom endpoint. | Exact custom-endpoint header behavior for a Console OAuth profile is not explicitly stated in the consulted docs; do not assume it avoids Hacienda. It is not the Claude.ai subscription route. |
| Custom gateway credential | `ANTHROPIC_AUTH_TOKEN` -> `Authorization: Bearer`; `ANTHROPIC_API_KEY` -> `x-api-key`; `apiKeyHelper` -> both. These replace the saved subscription login for requests. | Hacienda receives its gateway credential, not the subscription credential, and forwards with its own upstream provider credential. Billing follows that upstream credential. This is the documented no-subscription-credential alternative, not subscription usage. |
| Amazon Bedrock | Claude Code uses AWS credentials (AWS SDK credential chain/SSO, request signing) or a Bedrock API key/token, selected by `CLAUDE_CODE_USE_BEDROCK`; the request destination is the AWS Bedrock endpoint or configured Bedrock gateway. Bedrock keys use `Authorization: Bearer` on the raw API. | The Hacienda boundary receives AWS/Bedrock credentials if it terminates and authenticates the provider request. It does not need Claude.ai credentials. This uses Bedrock billing, not a claude.ai subscription. |
| Google Cloud Agent Platform (formerly Vertex AI) | Claude Code obtains Google Cloud credentials through ADC, service-account key file, or environment; requests go to the configured Agent Platform endpoint (`ANTHROPIC_VERTEX_BASE_URL`) or Google host. The Claude Code setup page does not specify the precise wire header for each credential source. | The boundary receives Google Cloud auth if it terminates the authenticated request. It does not need Claude.ai credentials. This uses Google Cloud billing, not a claude.ai subscription. |
| Microsoft Foundry | Foundry resource API key, Microsoft Entra credential chain, or `ANTHROPIC_FOUNDRY_AUTH_TOKEN`; latter is explicitly sent as `Authorization: Bearer`. Requests go to the Foundry resource/base URL. The consulted Claude Code docs do not name the exact header for the Foundry API-key mode. | The boundary receives Azure/Foundry credentials if it terminates the authenticated request. It does not need Claude.ai credentials. This uses Azure/Foundry billing, not a claude.ai subscription. |
| Anthropic Claude apps gateway | User signs in to the gateway with corporate IdP; gateway holds upstream credentials and routes to a configured provider. | Hacienda/gateway receives a gateway session token, not the user's Claude.ai subscription credential. This replaces Claude.ai sign-in and does not use subscription limits. |

The cloud routes can avoid Anthropic subscription credentials because they authenticate to their respective providers. They do not satisfy the narrower requirement to use the user's Claude.ai subscription while keeping its credential away from the mediation boundary.

## Technical result versus approval

The technical finding about client configuration and request headers is distinct from Anthropic's published product-policy restriction above. This note does not determine how that policy applies to a specific Rune deployment; absent written mutual agreement from Anthropic, do not use the Claude.ai subscription route through Hacienda. M0 supplier/firm approval remains required before any real account or matter data is used.

## Evidence and limits

Official pages checked on 2026-12-06:

- [Claude Code authentication](https://code.claude.com/docs/en/authentication) — account types, credential precedence, subscription and Console sign-in.
- [Legal and compliance](https://code.claude.com/docs/en/legal-and-compliance) — conditions for offering Claude Code in products and restrictions on third-party handling of Claude.ai login credentials.
- [Other LLM gateways](https://code.claude.com/docs/en/llm-gateway) — subscription behavior when a custom gateway is configured; states that a base URL alone preserves subscription usage but forwards OAuth authorization and capability.
- [Connect Claude Code to an LLM gateway](https://code.claude.com/docs/en/llm-gateway-connect) — endpoint configuration, credential/header mappings, and precedence.
- [Gateway compatibility guide](https://code.claude.com/docs/en/llm-gateway-protocol) — endpoint paths and exact `Authorization`/`anthropic-beta` behavior for claude.ai login at a custom endpoint.
- [Enterprise network configuration](https://code.claude.com/docs/en/network-config) — HTTP(S) proxy support.
- [Claude Code on Amazon Bedrock](https://code.claude.com/docs/en/amazon-bedrock) and [AWS Bedrock API keys](https://docs.aws.amazon.com/bedrock/latest/userguide/api-keys-use.html) — AWS credential chain and bearer-key route.
- [Claude Code on Google Cloud's Agent Platform](https://code.claude.com/docs/en/google-vertex-ai) — Google Cloud credential sources and custom endpoint variable.
- [Claude Code on Microsoft Foundry](https://code.claude.com/docs/en/microsoft-foundry) and [Microsoft Foundry REST authentication](https://learn.microsoft.com/en-us/azure/ai-services/reference/rest-api-resources) — Azure credential sources and auth headers.
- [Claude apps gateway](https://code.claude.com/docs/en/claude-apps-gateway) — gateway IdP sign-in, server-held upstream credential, and supported providers.

The consulted official docs do not decide contractual or account-specific permission. They also do not fully specify the exact HTTP header for every Google Cloud ADC credential source, a Console OAuth profile sent to an arbitrary `ANTHROPIC_BASE_URL`, or the Foundry API-key mode; neither gap changes the subscription-OAuth finding because Anthropic explicitly documents the claude.ai-login header behavior.

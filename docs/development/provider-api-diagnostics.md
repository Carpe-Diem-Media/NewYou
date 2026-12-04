# Provider API diagnostics

Use this runbook when an external API call fails at connection, authorization or response handling. For application telemetry and evidence retention, see the [observability runbook](observability-runbook.md).

## Before sending a control request

1. Read the current provider documentation. Confirm the environment, integration, endpoint, method, credential type and required scope. Check the credential's active state, scopes and any IP allowlist without printing or changing them.
2. Choose the lowest-impact read that answers the open question. Confirm the authorization covers its environment, credential purpose, endpoint, method, network route and budget. An authorized campaign covers each read within its scope and remaining budget without per-request approval. Use the same endpoint and environment when comparing clients.
3. Use the ticket or approved incident record as a shared request ledger. Reserve one numbered slot before sending. Count owner and agent requests together, including failures, pagination and sends whose outcome is uncertain. A script restart, key change or client change does not replenish the budget. Stop when the evidence is sufficient or the budget is exhausted.
4. Record UTC time, client and version, method and endpoint template, TEST integration label, attempt number, HTTP status, bounded error classification and available correlation ID. Keep authorization headers, raw bodies, private references and payment data out of shared evidence.

## Interpret the result

| Observation | Evidence to record |
| --- | --- |
| DNS, TLS or connection failure before HTTP | Record the transport stage. Check the hostname, approved network route and TLS trust. |
| Structured Cloudflare Error 1010 | Record a client-signature denial. The documented error identifies the denial. Cloudflare headers can also appear on successful responses. |
| Documented provider credential or permission error | Record the recognized error and scope boundary. A bare 401 or 403 leaves the cause unknown. |
| HTML, malformed JSON or an unrecognized envelope | Record status, bounded media type and correlation if present. Leave the cause unknown. |
| HTTP success with a valid API envelope | Record what that endpoint proves. Payment and refund qualification still require Commerce evidence. |

Escalate unexplained denial to the provider with the sanitized record. Keep the original application obligation visible when the outcome is uncertain. A denied or missing response after a monetary request cannot authorize another send. Keep TLS verification enabled and use the approved network path. Browser impersonation, security-control changes, key rotation and permission escalation are outside the diagnostic control.

## Paystack TEST read-only control

[Paystack's API-key guide](https://paystack.com/docs/developer-tools/api-keys/) documents restricted backend keys and scope. [The Transaction API](https://paystack.com/docs/api/transaction/) documents List and Verify as distinct reads. Refund scopes and refund evidence are separate. The TEST webhook signing secret is separate from the API credential. [Paystack restricted keys and webhook signing](https://support.paystack.com/en/articles/11633026)

Use this example only for an authorized **direct HTTPS Transaction List** read on the isolated TEST integration. If organizational policy requires a proxy, stop before running it and use the approved route under the campaign's authorization. The example disables ambient proxies and TLS session-key logging while retaining certificate validation. It checks for jq and cURL 8.4.0 or later before prompting for a key or sending a request. That cURL version enforces the transfer limit even when the response size is unknown. The key goes through standard input and the private temporary response is removed on exit. [cURL proxy options](https://curl.se/docs/manpage.html#--proxy) · [cURL environment variables](https://curl.se/docs/manpage.html#ENVIRONMENT) · [cURL response limit](https://curl.se/docs/manpage.html#--max-filesize)

~~~bash
(
  set +x
  set +a
  unset SSLKEYLOGFILE || exit 1
  command -v jq >/dev/null 2>&1 || {
    printf 'jq is required. No request sent.\n'
    exit 1
  }

  curl_version=$(curl -q --version 2>/dev/null) || curl_version=
  curl_banner=${curl_version%%$'\n'*}
  if [[ ! $curl_banner =~ ^curl[[:space:]]+([0-9]{1,3})\.([0-9]{1,3})\.[0-9]{1,3}([[:space:]]|$) ]] ||
    ((10#${BASH_REMATCH[1]} < 8 || (10#${BASH_REMATCH[1]} == 8 && 10#${BASH_REMATCH[2]} < 4)))
  then
    printf 'cURL 8.4.0 or later is required. No request sent.\n'
    exit 1
  fi

  umask 077
  diagnostic_dir=$(mktemp -d) || exit 1
  trap 'rm -rf -- "$diagnostic_dir"' EXIT
  unset diagnostic_key
  IFS= read -r -s -p 'Authorized restricted Paystack TEST key: ' diagnostic_key || exit 1
  printf '\n'
  [[ $diagnostic_key =~ ^rk_test_[A-Za-z0-9_-]+$ ]] || {
    printf 'Expected a restricted TEST key. No request sent.\n'
    exit 1
  }

  date -u '+UTC %Y-%m-%dT%H:%M:%SZ'
  printf '%s\n' "$curl_banner"
  if printf 'Authorization: Bearer %s\nAccept: application/json\n' "$diagnostic_key" |
    curl -q --header @- --proxy '' --noproxy '*' --silent --proto '=https' --retry 0 --max-redirs 0 \
      --connect-timeout 5 --max-time 15 --max-filesize 16384 \
      --output "$diagnostic_dir/body" \
      --write-out '%{http_code}\n%{content_type}\n%header{cf-ray}\n' \
      'https://api.paystack.co/transaction?perPage=1&page=1' >"$diagnostic_dir/meta"
  then
    curl_exit=0
  else
    curl_exit=$?
  fi
  unset diagnostic_key

  mapfile -t diagnostic <"$diagnostic_dir/meta"
  printf 'cURL exit %s\n' "$curl_exit"
  [[ ${diagnostic[0]:-} =~ ^[0-9]{3}$ ]] && printf 'HTTP %s\n' "${diagnostic[0]}"
  case ${diagnostic[1]:-} in
    application/problem+json*) printf 'Media type application/problem+json\n' ;;
    application/json*) printf 'Media type application/json\n' ;;
    text/html*) printf 'Media type text/html\n' ;;
  esac
  [[ ${diagnostic[2]:-} =~ ^[A-Za-z0-9-]{1,64}$ ]] &&
    printf 'Cloudflare correlation %s\n' "${diagnostic[2]}"

  [[ $curl_exit == 0 ]] || exit "$curl_exit"
  jq -er '
    if type != "object" then "Unrecognized JSON"
    elif .error_code == 1010 or .type == "https://developers.cloudflare.com/support/troubleshooting/http-status-codes/cloudflare-1xxx-errors/error-1010/"
      then "Cloudflare Error 1010"
    elif .status == false and .message == "This restricted key is not permitted to perform this action"
      then "Paystack restricted-key permission denial"
    elif .status == false and .message == "Invalid key"
      then "Paystack invalid-key response"
    elif .status == true then "Paystack API success envelope"
    elif .status == false then "API error envelope, cause requires confirmation"
    else "Unrecognized JSON" end
  ' "$diagnostic_dir/body" 2>/dev/null || printf 'No recognizable JSON body\n'
)
~~~

The classifier emits fixed labels. Interpret the envelope together with HTTP status. Verify by reference needs its own approved slot and exact private source binding.

## WELL-194 incident, 3 December 2026

Five earlier Verify attempts returned 403 against a ceiling of four. Their causes remain unknown. Two separately authorized Transaction List controls used the reported same restricted TEST key and endpoint. Python urllib received HTTP 403 with structured Cloudflare Error 1010. Ordinary cURL received HTTP 200 with a successful Paystack envelope. The successful response also carried Cloudflare headers. The total across Verify and List was seven requests. This comparison applies to Transaction List. [Edge denial receipt](https://app.plane.so/symphony-development/browse/WELL-194#comment-2e6efb05-ba26-4c6f-bcaf-86b6428f5b82) · [Successful control receipt](https://app.plane.so/symphony-development/browse/WELL-194#comment-4bcf5a62-9323-429f-bdcd-a8f2fcce7ded) · [Cloudflare Error 1010](https://developers.cloudflare.com/support/troubleshooting/http-status-codes/cloudflare-1xxx-errors/error-1010/)

## Keep the evidence boundaries

- **Manual control** exercises the named client and provider endpoint within the recorded scope.
- **Offline regression** exercises bounded collection, classification, redaction, request counts and durable unresolved outcomes. NewYou uses a controlled receiver and a separate egress-disabled DEV proof for DEV-only Verify. Ordinary CI uses synthetic credentials and local receivers.
- **Actual application stack** requires a separately authorized provider experiment using the pinned Req/Finch path, with real egress and application effects recorded where applicable. Current external Req/Finch compatibility for this incident remains unverified. Keep cURL as a diagnostic tool and retain the existing application transport.

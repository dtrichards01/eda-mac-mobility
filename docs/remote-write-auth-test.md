# Remote Write: raw API key in the Authorization header

## The question

NAC authenticates with a raw API key and no scheme:

```
Authorization: sk_live_<key-value>
```

Which Destination setting produces that header?

## Answer

Use a custom header under `writeOptions.headers` and leave `authorization` out:

```yaml
apiVersion: remotewrite.eda.nokia.com/v1
kind: Destination
metadata:
  name: nac
  namespace: <namespace>
spec:
  url: https://<nac-host>/<remote-write-path>
  writeOptions:
    headers:
      - name: Authorization
        value: sk_live_<key-value>
```

`authorization.type` is not a list of auth methods. EDA sends
`<type> <credentials>`, so `type: APIKey` gives `Authorization: APIKey sk_live_...`,
which is not what NAC expects. An empty `type` sends no Authorization header at all.

The header value is stored in plain text in the Destination CR, the same as
`authorization.credentials`. Restrict who can read Destinations.

## Test (WSL #3 lab, 2026-11-20)

An echo server logged the headers on each remote write request from `eda-prw`.
Four Destinations, all fed by one Export ([test.yaml](../manifests/rw-auth-test/test.yaml)):

| Destination setting | Authorization header received |
|---|---|
| `authorization: {type: "", credentials: sk_live_test_A}` | none |
| `writeOptions.headers: [{name: Authorization, value: sk_live_test_B}]` | `sk_live_test_B` |
| `authorization: {type: APIKey, credentials: sk_live_test_C}` | `APIKey sk_live_test_C` |
| `authorization: {credentials: sk_live_test_D}` (default type) | `Bearer sk_live_test_D` |

Each variant received 4 requests in 45 s, and every Destination reported
`reachable: true`. Only the custom-header variant matches the NAC format.

```bash
./scripts/run-on-wsl.sh rw-auth          # run and clean up
KEEP=1 ./scripts/run-on-wsl.sh rw-auth   # leave resources in place
```

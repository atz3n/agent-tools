# The `pia-network` Service Network

The interface view is in [../README.md](../README.md) (*Service Network*). This
document is the topology's reasoning, the one-time cut-over, and the checklist for
the one host topology the automated suite cannot reach.

| Fact | Value |
|---|---|
| Network name | `pia-network` — fixed, not configurable: it is the contract between the compose projects, the image and the skills |
| Subnet | `10.197.0.0/16`, override with `PIA_NETWORK_SUBNET` (read by `pia`; service scripts only quote it in the command they suggest) |
| Who creates it | `pia init` owns the lifecycle; `pia run`/`create` keep an implicit ensure. The `servers/*/scripts/run-docker.sh` scripts only assert it — never `docker network create`: inside a `--docker` session that create lands on the nested daemon, whose bridge appears beside the agent's own route in the shared namespace and can take the agent's address. A missing network makes them exit non-zero with the exact `docker network create --subnet <subnet> pia-network` one-liner for pia-less hosts. Compose declares the network `external: true`, so no compose project ever removes it |
| Why the subnet is declared | nested `dockerd` claims `172.17`/`172.18` inside a `--docker` daemon's namespace; a network on those ranges would be shadowed there and the nested fence (a CIDR match) would silently stop matching |
| Address of a service | its compose `container_name` (`gh-proxy`, `odoo-proxy`, `tasks-server`, `llm-proxy`, `thunderbird-proxy`) — renaming one breaks every agent that resolves it |

A wrong-subnet network stops a `--docker` session and only warns a plain agent:
names resolve on any subnet, but the fence is only meaningful on the declared
one. `pia doctor fix network` rebuilds it in place — members are disconnected,
the network recreated, the same members reconnected, fences re-applied — with no
container stopped or recreated.

A nested daemon that already holds a network overlapping the outer prefix (a
legacy script run, a manual create) is reported — by `pia doctor` and on every
session touch (`exec`/`sh`/`run`/`resume`) — naming the nested `docker network
rm` that removes it; nothing is auto-removed.

## Cut-over (one time per host)

There is no backward-compatible path: agent containers created before this
network exist are stale artifacts whose inference fails with `ENOTFOUND`.

```bash
pia doctor fix network                 # the network, on the configured subnet
for s in github odoo tasks llm thunderbird; do
    (cd servers/${s}-proxy 2>/dev/null || cd servers/${s}-server) && ./scripts/run-docker.sh
done                              # services restart onto pia-network
bash harnesses/pia/scripts/build-docker.sh    # the image carries the new default
pia rm <NAME> && pia run <NAME> …      # recreate every agent container
```

Services must be on `pia-network` before agents resolve names; that ordering is the only
one the cut-over depends on.

## Rootless Docker

A rootless engine is fully supported by this topology — containers reach each
other by name inside the user's own namespace, and nothing needs a host port.
What does not work there, and is not used: `host.docker.internal` (it resolves
into a namespace without the host's published ports) and publishing on a bridge
gateway address (the bind fails, and the service never starts). The one place a
host address is still needed is llm-proxy's `mlx-serve` route reaching a model
server on the host — see `servers/llm-proxy/README.md`.

## Verifying a rootless host

The automated suite runs on a rootful or Desktop engine, so these are the
commands for the one topology it cannot reach. Run them in order from the
repository root and keep every line of output beside the `rootless` line from
step 0; each step names what it settles.

```bash
# 0 — the engine this checklist is about; record this line with the results
docker info -f '{{.SecurityOptions}}'          # must contain: name=rootless

# 1 — the network exists on the declared subnet, service attached to both faces
cd servers/llm-proxy && ./scripts/run-docker.sh && cd ../..
docker network inspect pia-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # 10.197.0.0/16, or $PIA_NETWORK_SUBNET
docker container inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' llm-proxy
                                               # llm-proxy_llm-proxy-network pia-network

# 2 — a plain agent reaches inference by name, and keeps outbound
harnesses/pia/scripts/pia.sh create qa-rootless
docker start pia-qa-rootless
docker exec pia-qa-rootless curl -s -o /dev/null -w '%{http_code}\n' http://llm-proxy:8089/openrouter/v1/models
                                               # 200 — the route every host with an OpenRouter key serves
docker exec pia-qa-rootless curl -s -o /dev/null -w '%{http_code}\n' http://llm-proxy:8089/mlx-serve/health
                                               # 200 with a local model server, 502 without one; either
                                               # way the proxy answered, which is what is under test
docker exec pia-qa-rootless curl -s -o /dev/null -w '%{http_code}\n' https://example.com
                                               # 200

# 3 — a --docker agent has no namespace of its own, so it inherits the daemon's
harnesses/pia/scripts/pia.sh create qa-rootless-dk --docker
docker start pia-qa-rootless-dk-dind && sleep 5 && docker start pia-qa-rootless-dk
docker exec pia-qa-rootless-dk curl -s -o /dev/null -w '%{http_code}\n' http://llm-proxy:8089/openrouter/v1/models
                                               # 200
docker exec pia-qa-rootless-dk-dind docker network inspect bridge \
    -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # must NOT equal the subnet in step 1: a nested
                                               # engine on that range makes the fence meaningless

# 4 — a raw docker start is not one of pia's bring-up paths, so the
#     daemon comes up unfenced and the doctor names it; the fixer puts the rule back
harnesses/pia/scripts/pia.sh doctor 2>&1 | grep 'no nested-container fence'
                                               # the line naming this daemon; a daemon pia
                                               # brought up itself would already be fenced
harnesses/pia/scripts/pia.sh doctor fix network
LLM_IP="$(docker container inspect \
    -f '{{with index .NetworkSettings.Networks "pia-network"}}{{.IPAddress}}{{end}}' llm-proxy)"
docker exec pia-qa-rootless-dk-dind iptables -S FORWARD | grep -- '-j DROP'
                                               # -A FORWARD -d 10.197.0.0/16 -j DROP
docker exec pia-qa-rootless-dk-dind docker run --rm alpine:3.22 sh -c \
    "nc -z -w 5 $LLM_IP 8089 && echo 'REACHED: the fence is not cutting' || echo 'blocked, as designed'"
docker exec pia-qa-rootless-dk-dind nc -z -w 5 "$LLM_IP" 8089 \
    && echo 'reached, as designed' || echo 'BLOCKED: the fence cut the daemon too'

# 5 — the report, and the repair that stops nothing
harnesses/pia/scripts/pia.sh doctor; echo "exit=$?"
                                               # healthy: one line, exit 0; otherwise one line
                                               # per finding naming the object and its command
                                               # (a host with pre-rollout agents lists them)
docker container inspect -f '{{.State.StartedAt}}' llm-proxy   # remember this
PIA_NETWORK_SUBNET=10.253.0.0/16 harnesses/pia/scripts/pia.sh doctor fix network
docker network inspect pia-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # 10.253.0.0/16, llm-proxy still Up
harnesses/pia/scripts/pia.sh doctor fix network
docker network inspect pia-network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}'
                                               # back to the configured subnet, and the
                                               # StartedAt above unchanged — nothing restarted

# 6 — record the output under the feature's QA Test Results, then clean up
harnesses/pia/scripts/pia.sh rm qa-rootless
harnesses/pia/scripts/pia.sh rm qa-rootless-dk
```

A refusal at step 3 — `Cannot install the nested-container fence` — means the
fence is not installable in that namespace: record it as a finding about the
engine, not about the network, and note that step 2 is the part every host must
pass.

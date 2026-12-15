# High-level design

How the lab fits together, from the host up to Calico Enterprise. For the build steps, see the [README](README.md).

## Layers

```mermaid
flowchart TB
    subgraph host["Host: Ubuntu 24.04, 192.168.0.200 (HVM cluster)"]
        ovs["Open vSwitch bridge on the host NIC<br/>Morpheus network: Compute, 192.168.0.0/24"]
        mgr["Morpheus Manager VM<br/>192.168.0.201"]
        subgraph hks["HKS cluster: Kubernetes 1.34, 4 KVM VMs"]
            m["master<br/>.210"]
            w1["worker-1<br/>.211"]
            w2["worker-2<br/>.212"]
            w3["worker-3<br/>.213"]
        end
        mgr --- ovs
        m --- ovs
        w1 --- ovs
        w2 --- ovs
        w3 --- ovs
    end
    router["Home router<br/>192.168.0.1"] --- ovs
    mgr -. "builds, refreshes, scales" .-> hks
```

| Layer | What | Owner |
|---|---|---|
| Hardware | One host on a flat `192.168.0.0/24` network | |
| Virtualisation | HVM cluster: KVM, with Open vSwitch on the host NIC | Morpheus |
| VMs | Morpheus Manager, plus the 4 HKS nodes from the IP pool `.210` to `.229` | Morpheus |
| Kubernetes | HKS: Kubernetes, Rook Ceph storage, Prometheus, Fluent Bit | Morpheus |
| Networking and security | Calico Enterprise, installed over HKS's Calico Open Source | Tigera operator |

## Inside the cluster

```mermaid
flowchart LR
    subgraph ns_op["tigera-operator"]
        op["Tigera operator<br/>v1.42.11"]
    end
    subgraph ns_cs["calico-system"]
        node["calico-node<br/>on every node"]
        typha["Typha"]
        kc["kube-controllers"]
        apisrv["Calico API server"]
        ui["Web console<br/>(calico-manager :9443)"]
    end
    subgraph ns_logs["Logs"]
        fluentd["fluentd<br/>on every node"]
        linseed["Linseed"]
        es["Elasticsearch<br/>on Rook Ceph"]
        kb["Kibana"]
    end
    subgraph hksown["From HKS"]
        prom["Prometheus operator"]
        ceph["Rook Ceph<br/>StorageClass tigera-elasticsearch"]
    end
    op --> ns_cs
    op --> ns_logs
    node -- "flow and DNS logs" --> fluentd --> linseed --> es
    ui --> linseed
    es --- ceph
    op -. "uses for Calico metrics" .-> prom
```

- The Tigera operator manages everything in Calico Enterprise. Morpheus refreshes left it alone.
- Calico Enterprise reuses two things HKS already runs: the Prometheus operator and Rook Ceph storage.

## Pod and VM networking

| Setting | Value |
|---|---|
| Pod CIDR (IP pool) | `172.20.0.0/16` |
| Service CIDR | `172.30.0.0/16` |
| Between nodes | Native routing, with a BGP mesh between the nodes. VXLAN only across subnets, and all nodes share one subnet here. |
| Pod traffic leaving the cluster | NAT to the node IP |
| Dataplane | iptables |

```mermaid
flowchart LR
    subgraph cluster["HKS cluster"]
        client["client pod"]
        fe["frontend pod"]
        np["NodePort on every node"]
        np --> fe
    end
    vm["VM on HVM<br/>192.168.0.201<br/>(GlobalNetworkSet hvm-vms)"]
    vm -- "VM to pod: NodePort" --> np
    client -- "pod to VM, 443: allowed" --> vm
    fe -. "pod to VM: blocked by policy" .-> vm
```

- **VM to pod.** The VM calls a NodePort on any node. A VM can't reach pod IPs directly yet, because nothing outside the cluster has a route to `172.20.0.0/16`.
- **Pod to VM.** Calico policy is enforced at the pod. The VM sits in a `GlobalNetworkSet`, so policy and flow logs name it `hvm-vms`, not a bare IP. The VM sees the node IP as the source, because of the NAT.
- **VM to pod IP, directly.** Two ways: peer Calico with the network over BGP, so pod routes are advertised, or turn off NAT for pod traffic to the VM range and add a route on the network. Not tested yet.

## Policy

The `security` tier (order 100) is evaluated before `default`.

| Tier | Policy order | Policy | Does |
|---|---|---|---|
| `security` | 1000 | `demo-default-deny` (staged) | Shows what a default deny would block, without blocking |
| `security` | 100 | `demo-hvm-vms-client-only` | Only the client pod may reach `hvm-vms` |
| `default` | 100 | `backend-from-frontend` | Backend accepts the frontend only |
| `default` | 110 | `client-egress` | Client may reach the frontend, DNS, and `*.hpe.com` |
| `default` | 105 | `client-to-hvm-vms` | Client may reach `hvm-vms` on 443 |

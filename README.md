# Calico Enterprise on HPE Morpheus Kubernetes Service (HKS)

Build an HKS cluster with HPE Morpheus, then upgrade its built-in Calico Open Source to Calico Enterprise.

For how the pieces fit together, see the [high-level design](HLD.md).

**Result:** the standard Calico Open Source to Calico Enterprise operator upgrade works on HKS as shipped. It took about 10 minutes, and Calico Enterprise survives Morpheus cluster refreshes and node reboots.

> **An HKS Kubernetes upgrade from Morpheus puts Calico Open Source back.** At the end of the upgrade, Morpheus re-applies its own Calico manifest. See [Tested so far](#9-tested-so-far-and-whats-left).

| | Version |
|---|---|
| HPE Morpheus | 9.1.2, with an HVM cluster on Ubuntu 24.04 |
| HKS layout | Kubernetes 1.34 Cluster on HVM (Ubuntu 24.04) |
| Kubernetes | v1.34.13 |
| Calico, as installed by HKS | Open Source v3.31.5 (Tigera operator v1.40.8) |
| Calico, after the upgrade | Enterprise v3.23.6 (Tigera operator v1.42.11) |

## Contents

1. [Lab setup](#lab-setup)
2. [Create the HVM cluster](#1-create-the-hvm-cluster)
3. [Set up the network](#2-set-up-the-network)
4. [Create a service plan](#3-create-a-service-plan)
5. [Build the HKS cluster](#4-build-the-hks-cluster)
6. [Check what HKS installed](#5-check-what-hks-installed)
7. [Upgrade to Calico Enterprise](#6-upgrade-to-calico-enterprise)
8. [Open the web console](#7-open-the-web-console)
9. [Try the demo policies](#8-try-the-demo-policies)
10. [Tested so far, and what's left](#9-tested-so-far-and-whats-left)
11. [Known issues](#known-issues)

## Lab setup

- One host (4 cores, 8 threads, 32 GB RAM, 1 TB NVMe) on a flat `192.168.0.0/24` network, with the gateway at `.1`.
- Install media from HPE:
  - `HPE_HVM_Install_24.04_S6E64-11302.iso` for the host (Ubuntu 24.04 with HVM)
  - `HPE_Morpheus_Manager_SW_image_v9.1.2-1_S6E64-11298.iso` for the Morpheus Manager VM
  - a Morpheus licence file
- The Morpheus Manager VM on that host: 4 vCPU and 12 GB.
- HKS nodes: 1 control plane and 3 workers, each with 2 vCPU and 4 GB.

> **4 GB nodes are too small for Calico Enterprise.** Everything installed and ran, but workers with log storage ran out of memory under load. Use at least 6 GB per node, or more hosts.

You also need:
- a Calico Enterprise licence (`license.yaml`)
- a registry pull secret (`tigera-pull-secret.json`)
- `kubectl` on your workstation

## 1. Create the HVM cluster

**Infrastructure > Clusters > + Add Cluster > HVM**

| Field | Value |
|---|---|
| Layout | **HVM 1.3 Cluster on HVM/Ubuntu 24.04** |
| Host | the host's IP, with an SSH user and password |
| Management and compute interface | the host NIC, for example `enp2s0` |
| Storage | local storage |

![HVM cluster settings](images/01-hvm-cluster.png)

- **Don't pick an HVM 2.0 layout.** Those are for Ubuntu 26.04 hosts, and on a 24.04 host they fail with "version 24.04 does not match layout version 26.04".
- The build takes about 3 minutes. The host's network drops briefly while Morpheus moves its IP onto an Open vSwitch bridge.

## 2. Set up the network

**Wait for Morpheus to import the networks.** About 10 minutes after the HVM cluster is ready, the networks **Compute** and **Management** appear under **Infrastructure > Network > Networks**. Until then the list is empty. Refreshing doesn't speed it up, and you can't create the network by hand.

1. **Infrastructure > Network > IP Pools > + Add**. Create `home-lab-pool` with the range `192.168.0.210` to `192.168.0.229`. Keep it outside your router's DHCP range.

![IP pool](images/02-ip-pool.png)

2. Edit the **Compute** network:

| Field | Value |
|---|---|
| CIDR | the imported value, here `192.168.0.200/24`, worked as is |
| Gateway | `192.168.0.1` |
| DNS | `8.8.8.8` |
| DHCP server | off |
| Network pool | `home-lab-pool` |

Imported networks, before editing:

![Imported networks](images/02-networks-imported.png)

The edited Compute network. Set the network pool to `home-lab-pool` further down the same form.

![Edit Compute network](images/02-edit-compute-network.png)

3. Leave **Management** as it is.

## 3. Create a service plan

HKS needs at least 3 workers, and the smallest stock plan is 8 GB. To fit on one host, create a smaller plan.

**Administration > Plans & Pricing > + Add > Service Plan**

| Field | Value |
|---|---|
| Name | `2 CPU, 4GB Memory (lab)` |
| Code | `kvm-vm-4096-lab` |
| Provision type | KVM |
| Storage | 80 GB |
| Memory | 4096 MB |
| Cores / cores per socket | 2 / 1 |
| Max disks | 4 |
| Add volumes, customize root volume, customize extra volumes | all ticked |

![Service plan](images/03-service-plan.png)

Open the plan again after saving and check the values stuck.

## 4. Build the HKS cluster

**Infrastructure > Clusters > + Add Cluster > Kubernetes Cluster.** Don't pick External Kubernetes Cluster, which only registers an existing cluster.

| Field | Value |
|---|---|
| Layout | **HKS Kubernetes 1.34 Cluster on HVM (Ubuntu 24.04)**. It must say "on HVM". |
| Plan | `2 CPU, 4GB Memory (lab)` |
| Volumes | **two**: `root` 80 GB and `data` 40 GB |
| Network | Compute |
| Pod CIDR / service CIDR | `172.20.0.0/16` / `172.30.0.0/16` (the defaults) |
| Workers | 3, with the same plan, volumes and network |

![HKS layouts: pick the one that says "on HVM"](images/04-hks-layouts.png)

- With one volume you get "Two volumes are required for kubernetes server". Click **+** next to the root volume to add the data volume.

![Two volumes error](images/04-two-volumes-error.png)

- With fewer than 3 workers you get "Node Count must be at least 3".

The review page should look like this:

![Review](images/04-review.png)

The build takes about 10 minutes. Nodes get `.210` to `.213` from the pool.

![Clusters](images/04-clusters.png)

![HKS cluster](images/04-hks-cluster.png)


## 5. Check what HKS installed

Download the kubeconfig from the cluster page and save it as `~/.kube/hks-lab`.

```sh
export KUBECONFIG=~/.kube/hks-lab
kubectl get nodes
kubectl get tigerastatus
kubectl get installation default -o jsonpath='{.spec.calicoNetwork}{"\n"}'
```

HKS installs Calico Open Source **with the Tigera operator**, and that's what makes an in-place upgrade possible. It also installs Rook Ceph storage, a Prometheus stack and Fluent Bit.

## 6. Upgrade to Calico Enterprise

The Calico Enterprise doc [Upgrade from Calico Open Source](https://docs.tigera.io/calico-enterprise/latest/getting-started/upgrading/upgrading-calico-to-calico-enterprise/) assumes the latest Open Source release. HKS ships 3.31.5, and the direct upgrade worked.

**Prepare**

```sh
export KUBECONFIG=~/.kube/hks-lab

# Storage for log storage, on HKS's Rook Ceph
kubectl apply -f manifests/storageclass-tigera-elasticsearch.yaml

# Lab only: free memory on small nodes
kubectl -n monitoring patch prometheus k8s --type merge -p '{"spec":{"replicas":1}}'
kubectl -n monitoring patch alertmanager main --type merge -p '{"spec":{"replicas":1}}'
```

**Upgrade**

```sh
V=https://downloads.tigera.io/ee/v3.23.6/manifests
kubectl apply --server-side --force-conflicts -f $V/operator-crds.yaml
kubectl apply --server-side --force-conflicts -f $V/eck-operator-crds.yaml
kubectl apply --server-side --force-conflicts -f $V/tigera-operator.yaml

kubectl create secret generic tigera-pull-secret -n tigera-operator \
  --type=kubernetes.io/dockerconfigjson --from-file=.dockerconfigjson=tigera-pull-secret.json

kubectl apply -f manifests/custom-resources-lab.yaml
kubectl wait --for=condition=Available tigerastatus/apiserver --timeout=10m

kubectl create -f license.yaml
watch kubectl get tigerastatus
```

- **Skip `tigera-prometheus-operator.yaml`.** HKS already runs a Prometheus operator (v0.89) across all namespaces, and Calico Enterprise uses it.
- `manifests/custom-resources-lab.yaml` is the standard upgrade file, minus intrusion detection and policy recommendation, with small log storage. On larger nodes, use the standard `custom-resources-upgrade-from-calico.yaml`.

**Check**

```sh
kubectl get tigerastatus        # all Available, about 10 minutes after the CRDs
kubectl get installation default -o jsonpath='{.status.variant} {.status.calicoVersion}{"\n"}'
# TigeraSecureEnterprise v3.23.6
```

## 7. Open the web console

```sh
kubectl create sa lab-admin -n default
kubectl create clusterrolebinding lab-admin --clusterrole tigera-network-admin --serviceaccount default:lab-admin
kubectl create token lab-admin -n default --duration=24h

kubectl port-forward -n calico-system svc/calico-manager 9443:9443
```

Go to https://localhost:9443, choose **Token** and paste the token.

## 8. Try the demo policies

```sh
kubectl apply -f demo/01-app.yaml
sh demo/test.sh                     # before policies: everything allowed
kubectl apply -f demo/02-policies.yaml
sh demo/test.sh                     # after policies
```

| Test | Before | After | Policy |
|---|---|---|---|
| client to frontend | allowed | allowed | |
| client to backend | allowed | **blocked** | backend only accepts the frontend |
| client to support.hpe.com | allowed | allowed | DNS policy allows `*.hpe.com` |
| client to example.com | allowed | **blocked** | DNS policy blocks everything else |
| frontend to backend | allowed | allowed | |

The demo also adds a `security` tier with a **staged** default-deny. It blocks nothing, but each flow log shows what it would have done (`pending_policies`).

To see flows in the web console sooner, shorten the flush interval:

```sh
kubectl patch felixconfiguration default --type merge -p '{"spec":{"flowLogsFlushInterval":"15s","dnsLogsFlushInterval":"15s"}}'
```

### Pods and VMs on HVM

The Morpheus Manager VM (`192.168.0.201`) sits on the same Compute network as the HKS nodes, so it stands in for any VM on HVM.

**VM to pod:** expose the frontend as a NodePort and call it from the VM.

```sh
kubectl -n demo expose deploy frontend --name frontend-nodeport --type NodePort --port 80
kubectl -n demo get svc frontend-nodeport     # note the port
# from the VM
curl http://192.168.0.210:<port>              # works through any node
```

**Pod to VM, with policy:** put the VM in a named network set, and let only the client reach it.

```sh
kubectl apply -f demo/03-vm-policies.yaml
sh demo/test.sh
```

| Test | Result | Policy |
|---|---|---|
| VM to frontend (NodePort) | allowed | |
| client to VM, port 443 | allowed | `default.client-to-hvm-vms` |
| frontend to VM, port 443 | **blocked** | `security.demo-hvm-vms-client-only` |

Flow logs and the service graph show the VM as `hvm-vms` rather than a bare IP.

- A namespaced policy needs `namespaceSelector: global()` to match a `GlobalNetworkSet`.
- VMs can't reach pod IPs directly in this lab, because nothing outside the cluster has a route to the pod CIDR. Peering Calico with the network over BGP would advertise it.

## 9. Tested so far, and what's left

**Tested**

| Test | Result |
|---|---|
| Morpheus cluster **Refresh** | Calico Enterprise unchanged |
| Morpheus cluster **Refresh Daily** (the nightly job) | Calico Enterprise unchanged |
| HKS Kubernetes upgrade, 1.34.13 to 1.35.12, from Morpheus | Kubernetes upgraded and Calico Enterprise kept working through every node drain. **Then Morpheus re-applied its Calico Open Source manifest:** the operator went back to v1.40.8, the Installation to `variant: Calico`, and the pull secret to Morpheus's own. Running pods kept the Enterprise images and policy was still enforced, but the operator no longer manages Calico Enterprise. |
| Reboot a worker (one running Calico kube-controllers, Linseed and Kibana) | Node back in about 1 minute, every component Available again about 2.5 minutes after the reboot, Calico Enterprise unchanged, demo policies still enforced |

"Unchanged" means the operator, the Installation and every Calico Enterprise image matched a snapshot taken before the refresh, and every component stayed Available.

**Still to test**

| Test | Why it matters |
|---|---|
| Add a worker node from Morpheus | Does the new node get Calico Enterprise, or does Morpheus apply its own Calico? |
| Re-run the Calico Enterprise upgrade after an HKS upgrade | Is that enough to recover, as a workaround? |
| A Morpheus option to leave the CNI alone on upgrade | Would avoid the revert altogether |
| Power off the whole host and back on | Morpheus, HKS and Calico Enterprise all recover by themselves |
| VM to pod IP directly, using BGP | Needs a BGP-capable network |
| Run overnight on larger nodes | Stability without the memory pressure of 4 GB nodes |

## Known issues

| Issue | Fix |
|---|---|
| Networks don't appear after creating the HVM cluster | Wait about 10 minutes for the import |
| "version 24.04 does not match layout version 26.04" | Use the HVM 1.3 layout on Ubuntu 24.04 hosts |
| "Two volumes are required for kubernetes server" | Add a second (data) volume |
| "Node Count must be at least 3" | HKS needs at least 3 workers, so use a smaller plan |
| Nodes go NotReady and the Calico API stops answering | Out of memory on 4 GB nodes. Use bigger nodes. |
| After an HKS Kubernetes upgrade, Calico is Open Source again | Morpheus re-applies its Calico manifest at the end of the upgrade. Re-running the Calico Enterprise upgrade is the likely fix, not yet tested. |
| `curl https://www.hpe.com` fails with no policy in place | That site rejects curl. Test with `support.hpe.com`. |

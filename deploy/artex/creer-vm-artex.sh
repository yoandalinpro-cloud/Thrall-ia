#!/usr/bin/env bash
# Crée la VM « artex » sur Proxmox et y installe ARTEX automatiquement au 1er démarrage.
# A lancer en root dans le Shell du nœud pve (Proxmox > pve > Shell).
# Ne modifie aucune VM existante. Ajoute seulement le type « snippets » au stockage local si absent.
set -euo pipefail

NAME=artex; CORES=4; RAM=8192; DISK=60G; BRIDGE=vmbr0
IMG_URL=https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img
SUMS_URL=https://cloud-images.ubuntu.com/noble/current/SHA256SUMS
IMG=/var/lib/vz/template/cache/noble-server-cloudimg-amd64.img
SNIP=/var/lib/vz/snippets/artex-user.yaml

command -v qm >/dev/null || { echo "A lancer sur l'hôte Proxmox."; exit 1; }
if qm list | awk '{print $2}' | grep -qx "$NAME"; then echo "Une VM $NAME existe déjà, j'arrête."; exit 1; fi

VMID=$(pvesh get /cluster/nextid)
STORAGE=$(pvesm status --content images | awk 'NR>1 && $3=="active"{print $1}' | grep -m1 -x local-lvm || pvesm status --content images | awk 'NR>1 && $3=="active"{print $1; exit}')
FREE=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)
echo "VM $VMID « $NAME » : $CORES vCPU, $((RAM/1024)) Go RAM, $DISK sur $STORAGE (RAM libre sur l'hôte : $FREE Mo)"
[ "$FREE" -gt "$RAM" ] || { read -rp "Peu de RAM libre, continuer quand même ? (o/N) " r; [ "$r" = o ] || exit 1; }

echo "== Mot de passe du compte kadmin de la VM (il n'est affiché nulle part)"
while :; do read -rsp "Mot de passe : " P1; echo; read -rsp "Encore : " P2; echo; [ -n "$P1" ] && [ "$P1" = "$P2" ] && break; echo "Différents ou vides, recommence."; done
HASH=$(openssl passwd -6 "$P1"); unset P1 P2

echo "== Image Ubuntu 24.04 (vérifiée par SHA256)"
mkdir -p "$(dirname "$IMG")"
[ -f "$IMG" ] || wget -q --show-progress -O "$IMG" "$IMG_URL"
WANT=$(wget -qO- "$SUMS_URL" | awk '/noble-server-cloudimg-amd64.img$/{print $1}')
GOT=$(sha256sum "$IMG" | awk '{print $1}')
[ "$WANT" = "$GOT" ] || { echo "Somme SHA256 fausse, image supprimée."; rm -f "$IMG"; exit 1; }

echo "== Cloud-init"
CONTENT=$(pvesh get /storage/local --output-format json | sed -n 's/.*"content":"\([^"]*\)".*/\1/p')
echo "$CONTENT" | grep -q snippets || pvesm set local --content "$CONTENT,snippets"
mkdir -p "$(dirname "$SNIP")"
umask 077
cat > "$SNIP" <<YAML
#cloud-config
hostname: $NAME
users:
  - name: kadmin
    groups: [sudo]
    shell: /bin/bash
    lock_passwd: false
    passwd: '$HASH'
ssh_pwauth: true
package_update: true
packages: [qemu-guest-agent]
write_files:
  - path: /root/installer-artex.sh
    permissions: '0700'
    encoding: b64
    content: IyEvdXNyL2Jpbi9lbnYgYmFzaAojIEluc3RhbGxlIEFSVEVYIChwZW50ZXN0IGF1dG9ub21lLCBodHRwczovL2dpdGh1Yi5jb20vQmFhUmFpL0FSVEVYKSBzdXIgdW5lIFZNIFVidW50dSBkw6lkacOpZS4KIyBBIGxhbmNlciBlbiByb290IDogIHN1ZG8gYmFzaCBpbnN0YWxsZXItYXJ0ZXguc2gKIyBVdGlsaXNlIGxlcyBpbWFnZXMgb2ZmaWNpZWxsZXMgcHLDqS1jb25zdHJ1aXRlcyAoZ2hjci5pby9iYWFyYWksIHZlcnNpb24gZmlnw6llIDAuNy4xKS4KIyBOZSB0b3VjaGUgw6AgcmllbiBkJ2F1dHJlIHF1ZSAvb3B0L2FydGV4IGV0IGF1IHBhcXVldCBEb2NrZXIuCnNldCAtZXVvIHBpcGVmYWlsCgpWRVJTSU9OPSIwLjcuMSIKQ09NTUlUPSI0YWQxOTZlZDkyYTQwMTk4NGIwZjNlZmFiZTczZWY2Njk1NmQyMGUzIiAgICMgY29tbWl0IGx1IGV0IHbDqXJpZmnDqSBsZSAxNC8xMi8yMDI2CkRJUj0iL29wdC9hcnRleCIKT0xMQU1BPSIxOTIuMTY4LjIuMTA1OjExNDM0IiAgICAgICAgICAgICAgICAgICAgICAgICAjIE9sbGFtYSBkZSBpYWNlcnZlYXUgKGZhY3VsdGF0aWYpCgpbICIkKGlkIC11KSIgLWVxIDAgXSB8fCB7IGVjaG8gIkEgbGFuY2VyIGF2ZWMgc3Vkby4iOyBleGl0IDE7IH0KCmVjaG8gIj09IDEvNSBEb2NrZXIiCmlmICEgY29tbWFuZCAtdiBkb2NrZXIgPi9kZXYvbnVsbCB8fCAhIGRvY2tlciBjb21wb3NlIHZlcnNpb24gPi9kZXYvbnVsbCAyPiYxOyB0aGVuCiAgYXB0LWdldCB1cGRhdGUKICBhcHQtZ2V0IGluc3RhbGwgLXkgZG9ja2VyLmlvIGRvY2tlci1jb21wb3NlLXYyIGN1cmwgb3BlbnNzbApmaQpzeXN0ZW1jdGwgZW5hYmxlIC0tbm93IGRvY2tlcgoKZWNobyAiPT0gMi81IEZpY2hpZXJzIEFSVEVYIGRhbnMgJERJUiIKbWtkaXIgLXAgIiRESVIvZGF0YS90YXNrcyIgIiRESVIvZGF0YS9lZ3Jlc3MtYXVkaXQiICIkRElSL2tleXMiCmNkICIkRElSIgpjdXJsIC1mc1NMICJodHRwczovL3Jhdy5naXRodWJ1c2VyY29udGVudC5jb20vQmFhUmFpL0FSVEVYLyRDT01NSVQvZG9ja2VyLWNvbXBvc2UuZ2hjci55bWwiIC1vIGRvY2tlci1jb21wb3NlLnltbAoKaWYgWyAhIC1mIC5lbnYgXTsgdGhlbgogIHVtYXNrIDA3NwogIGNhdCA+IC5lbnYgPDxFTlYKQVJURVhfSU1BR0VfVEFHPSRWRVJTSU9OCiMgQ29uc29sZSBqb2lnbmFibGUgZGVwdWlzIGxlIExBTiAocHJvdMOpZ8OpZSBwYXIgbGUgamV0b24gZGUgc2V0dXAgcHVpcyB0b24gbW90IGRlIHBhc3NlKQpBUlRFWF9CSU5EX0FERFI9MC4wLjAuMApQT1NUR1JFU19VU0VSPWFydGV4ClBPU1RHUkVTX0RCPWFydGV4ClBPU1RHUkVTX1BBU1NXT1JEPSQob3BlbnNzbCByYW5kIC1oZXggMjQpCkFSVEVYX1JVTk5FUl9UT0tFTj0kKG9wZW5zc2wgcmFuZCAtaGV4IDMyKQpBUlRFWF9IT1NUX1dPUktTUEFDRV9ST09UPSRESVIvZGF0YS90YXNrcwpBUlRFWF9IT1NUX0FVRElUX1JPT1Q9JERJUi9kYXRhL2VncmVzcy1hdWRpdAojIEF1dG9yaXNlIEFSVEVYIMOgIHBhcmxlciDDoCBsJ09sbGFtYSBsb2NhbCAoc2lub24gaWwgcmVmdXNlIGxlcyBJUCBwcml2w6llcykKQVJURVhfTExNX1BSSVZBVEVfRU5EUE9JTlRTPSRPTExBTUEKIyBDbMOpIEFQSSDDoCBtZXR0cmUgcGx1dMO0dCBkYW5zIGxhIGNvbnNvbGUgOiBTeXN0ZW0gPiBMTE0KQU5USFJPUElDX0FQSV9LRVk9Ck9QRU5BSV9BUElfS0VZPQpFTlYKICBjaG1vZCA2MDAgLmVudgogIGVjaG8gIi5lbnYgY3LDqcOpIChtb3RzIGRlIHBhc3NlIGFsw6lhdG9pcmVzLCBsaXNpYmxlIHBhciByb290IHNldWxlbWVudCkuIgplbHNlCiAgZWNobyAiLmVudiBkw6lqw6AgcHLDqXNlbnQsIGdhcmTDqSB0ZWwgcXVlbC4iCmZpCgplY2hvICI9PSAzLzUgVMOpbMOpY2hhcmdlbWVudCBkZXMgaW1hZ2VzIChxdWVscXVlcyBHbywgcGF0aWVuY2UpIgpkb2NrZXIgY29tcG9zZSAtLXByb2ZpbGUgYnVpbGQtb25seSBwdWxsCgplY2hvICI9PSA0LzUgRMOpbWFycmFnZSIKZG9ja2VyIGNvbXBvc2UgdXAgLWQKCmVjaG8gIj09IDUvNSBWw6lyaWZpY2F0aW9uIgpmb3IgaSBpbiAkKHNlcSAxIDYwKTsgZG8KICBpZiBjdXJsIC1mc1MgaHR0cDovLzEyNy4wLjAuMTo4Nzg3L2FwaS9oZWFsdGggPi9kZXYvbnVsbCAyPiYxOyB0aGVuIG9rPTE7IGJyZWFrOyBmaQogIHNsZWVwIDUKZG9uZQpkb2NrZXIgY29tcG9zZSBwcwppZiBbICIke29rOi0wfSIgPSAxIF07IHRoZW4KICBJUD0kKGhvc3RuYW1lIC1JIHwgYXdrICd7cHJpbnQgJDF9JykKICBlY2hvCiAgZWNobyAiQVJURVggdG91cm5lIDogaHR0cDovLyRJUDo4Nzg3IgogIGVjaG8gIkpldG9uIGRlIHByZW1pw6hyZSBjb25uZXhpb24gKG5lIGxlIGNvbGxlIHBhcyBkYW5zIGxlIGNoYXQpIDoiCiAgZG9ja2VyIGNvbXBvc2UgbG9ncyBhcnRleCAyPiYxIHwgZ3JlcCAtbTEgIlNldHVwIHRva2VuIiB8fCBlY2hvICIgIC0+IGRvY2tlciBjb21wb3NlIC1mICRESVIvZG9ja2VyLWNvbXBvc2UueW1sIGxvZ3MgYXJ0ZXggfCBncmVwICdTZXR1cCB0b2tlbiciCmVsc2UKICBlY2hvICJBUlRFWCBuZSByw6lwb25kIHBhcyBlbmNvcmUuIFJlZ2FyZGUgOiBjZCAkRElSICYmIGRvY2tlciBjb21wb3NlIGxvZ3MgLS10YWlsPTEyMCBhcnRleCIKICBleGl0IDEKZmkK
runcmd:
  - systemctl enable --now qemu-guest-agent
  - bash /root/installer-artex.sh > /var/log/artex-install.log 2>&1
YAML
umask 022

echo "== Création de la VM $VMID"
qm create "$VMID" --name "$NAME" --cores "$CORES" --cpu host --memory "$RAM" \
  --net0 virtio,bridge="$BRIDGE" --scsihw virtio-scsi-pci --ostype l26 --agent 1 --onboot 1
qm set "$VMID" --scsi0 "$STORAGE:0,import-from=$IMG"
qm resize "$VMID" scsi0 "$DISK"
qm set "$VMID" --ide2 "$STORAGE:cloudinit" --boot order=scsi0 --ipconfig0 ip=dhcp \
  --cicustom "user=local:snippets/$(basename "$SNIP")"
qm start "$VMID"

echo "== Démarrage (l'IP arrive en 1-3 min, l'install ARTEX prend ensuite ~10 min)"
IP=""
for i in $(seq 1 60); do
  IP=$(qm guest cmd "$VMID" network-get-interfaces 2>/dev/null | grep -o '"ip-address" *: *"192\.168\.[0-9.]*"' | grep -o '192\.168\.[0-9.]*' | head -1 || true)
  [ -n "$IP" ] && break; sleep 5
done
echo
echo "VM $VMID « $NAME » créée. IP : ${IP:-pas encore connue (voir Proxmox > $VMID > Summary)}"
echo "Dans ~10 min : http://${IP:-<IP>}:8787"
echo "Jeton de 1re connexion : ssh kadmin@${IP:-<IP>} \"sudo grep 'Setup token' /var/log/artex-install.log\""

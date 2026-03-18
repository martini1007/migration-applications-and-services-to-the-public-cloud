#!/bin/bash

export DEBIAN_FRONTEND=noninteractive

retry() {
  local n=1 max="$${2:-8}" delay="$${3:-5}"
  until bash -c "$1"; do
    if (( n >= max )); then echo "ERROR: $1 failed after $n tries"; return 1; fi
    echo "WARN: $1 failed (try $n/$max)"; sleep "$delay"; n=$((n+1))
  done
}

echo 'Acquire::ForceIPv4 "true";' > /etc/apt/apt.conf.d/99force-ipv4

retry "apt-get update -y"
retry "apt-get upgrade -y"
retry "apt-get install -y ca-certificates curl gnupg lsb-release jq unzip snapd ufw git"

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
chmod a+r /etc/apt/keyrings/docker.gpg

echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | tee /etc/apt/sources.list.d/docker.list > /dev/null

apt-get update -y
apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

usermod -aG docker ubuntu
systemctl enable --now docker

retry "curl -fsSL https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip -o /root/awscliv2.zip"
unzip /root/awscliv2.zip -d /root
/root/aws/install
rm -rf /root/aws /root/awscliv2.zip
command -v aws >/dev/null 2>&1 || { echo 'AWS CLI not installed'; exit 1; }


snap install amazon-ssm-agent --classic
systemctl enable --now snap.amazon-ssm-agent.amazon-ssm-agent.service || true

ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp || true
ufw allow 80/tcp || true
ufw allow 443/tcp || true
ufw allow proto tcp from 172.16.0.0/12 to any port 9100
ufw --force enable
systemctl enable --now fail2ban

mkdir -p /opt/jupyter
chown ubuntu:ubuntu /opt/jupyter

DEVICE="/dev/nvme1n1"
for i in {1..10}; do
  if [ -b "$DEVICE" ]; then
    echo "Znaleziono $DEVICE"
    break
  fi
  echo "Czekam na $DEVICE..."
  sleep 5
done

if ! file -s $DEVICE | grep -q ext4; then
  mkfs -t ext4 $DEVICE
fi

mkdir -p /mnt/data

mount $DEVICE /mnt/data

echo "$DEVICE /mnt/data ext4 defaults,nofail 0 2" >> /etc/fstab

mkdir -p /mnt/data/{jupyterhub_data,authentik_db_data,npm_data,npm_letsencrypt,adguard_work}
chmod -R 777 /mnt/data


curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/$(. /etc/os-release && echo "$VERSION_CODENAME").noarmor.gpg | tee /usr/share/keyrings/tailscale-archive-keyring.gpg >/dev/null
curl -fsSL https://pkgs.tailscale.com/stable/ubuntu/$(. /etc/os-release && echo "$VERSION_CODENAME").tailscale-keyring.list | tee /etc/apt/sources.list.d/tailscale.list
apt-get update -y
apt-get install -y tailscale

systemctl enable tailscaled

TS_HAVE_OBJECT=0
TS_RESTORED=0

if [ -n "${tailscale_state_s3_bucket}" ] && [ -n "${tailscale_state_s3_key}" ]; then
  if aws s3api head-object --bucket "${tailscale_state_s3_bucket}" --key "${tailscale_state_s3_key}" >/dev/null 2>&1; then
    TS_HAVE_OBJECT=1
  fi

  mkdir -p /var/lib/tailscale

  if [ $${TS_HAVE_OBJECT} -eq 1 ]; then
    if aws s3 cp "s3://${tailscale_state_s3_bucket}/${tailscale_state_s3_key}" /var/lib/tailscale/tailscaled.state --quiet; then
      echo "Przywrócono stan Tailscale z S3"
      chown _tailscale:_tailscale /var/lib/tailscale/tailscaled.state || true
      TS_RESTORED=1
    else
      echo "UWAGA: head-object OK, ale pobranie state z S3 nie powiodło się"
    fi
  else
    echo "Brak obiektu state w S3 (pierwszy start?)"
  fi
else
  echo "tailscale_state_s3_bucket/key puste — pomijam restore"
fi

if [ $${TS_RESTORED} -eq 1 ]; then
  systemctl restart tailscaled
else
  systemctl start tailscaled
fi

tailscale up \
  --authkey="${tailscale_authkey}" \
  --hostname="${tailscale_hostname}" \
  --accept-dns=true \
  --advertise-tags="${tailscale_tags}" \
  --ssh=true

tailscale status || true
tailscale ip -4 || true

if [ -n "${tailscale_state_s3_bucket}" ] && [ -n "${tailscale_state_s3_key}" ]; then
  sleep 5
  if [ -f /var/lib/tailscale/tailscaled.state ]; then
    if [ $${TS_HAVE_OBJECT} -eq 0 ] || [ $${TS_RESTORED} -eq 1 ]; then
      aws s3 cp /var/lib/tailscale/tailscaled.state "s3://${tailscale_state_s3_bucket}/${tailscale_state_s3_key}" --quiet || true
      echo "Zapisano stan Tailscale do S3"
    else
      echo "Pominięto upload do S3 (obiekt istniał, a restore się nie powiódł) — chronię stary, dobry state"
    fi
  fi
fi

echo "Bootstrap zakończony."

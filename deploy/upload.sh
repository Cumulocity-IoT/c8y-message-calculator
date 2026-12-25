#!/usr/bin/env bash
# Uploads ./dist to the VM behind the employee login. Runs in .github/workflows/deploy.yml.
# The other end is deploy/vm/message-receive.sh in Cumulocity-IoT/c8y-sap-pricing-calculator.
set -euo pipefail
cd "$(dirname "$0")/.."
export AWS_REGION=${AWS_REGION:-eu-north-1} AWS_PAGER=""
HOST=cumulocity-message-calculator.presales-c8y.de
VM_USER=message-calculator
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

# The site allows no inline script: only a HOSTED=1 build runs there.
[ -s dist/theme.js ] || { echo "Build with HOSTED=1 first" >&2; exit 1; }
tar -C dist --exclude='*.map' -czf "$work/site.tgz" .

echo "== Connect"
instance=$(aws cloudformation describe-stacks --stack-name sap-calculator \
  --query "Stacks[0].Outputs[?OutputKey=='InstanceId'].OutputValue" --output text)
ssh-keygen -q -t ed25519 -N '' -C deploy -f "$work/key"
# The VM accepts this key for 60 seconds. Session Manager vouches for the VM, so
# there is no earlier host key to compare with.
aws ec2-instance-connect send-ssh-public-key --instance-id "$instance" --instance-os-user "$VM_USER" \
  --ssh-public-key "file://$work/key.pub" >/dev/null

echo "== Upload to $instance"
ssh -T -i "$work/key" -o IdentitiesOnly=yes -o BatchMode=yes -o ServerAliveInterval=15 \
  -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$work/known_hosts" \
  -o ProxyCommand="aws ssm start-session --target %h --document-name AWS-StartSSHSession --parameters portNumber=%p" \
  "$VM_USER@$instance" < "$work/site.tgz"

echo "== Check"
# Without a sign-in there must be nothing but the way to the login.
read -r code location < <(curl -s --retry 6 --retry-delay 5 --retry-all-errors -o /dev/null -w '%{http_code} %{redirect_url}\n' "https://$HOST/")
[[ "$code" = 302 && "$location" = "https://login.sap-calculator.presales-c8y.de/"* ]] || { echo "Expected a redirect to the login, got $code $location" >&2; exit 1; }
echo "Live: https://$HOST"

#!/usr/bin/env bash
set -euo pipefail

AWS_REGION="${AWS_REGION:-eu-central-1}"
PROJECT="${PROJECT:-jupyter}"
DRY_RUN="${DRY_RUN:-false}"

TF_BACKEND_BUCKET="${TF_BACKEND_BUCKET:-}"          
TF_BACKEND_PREFIX="${TF_BACKEND_PREFIX:-}"        
TF_BACKEND_DELETE_BUCKET="${TF_BACKEND_DELETE_BUCKET:-true}"
TF_STATE_LOCK_TABLE="${TF_STATE_LOCK_TABLE:-}"    

say(){ echo -e "\n=== $* ==="; }
run(){ if [[ "$DRY_RUN" == "true" ]]; then echo "DRY-RUN: $*"; else eval "$@"; fi }

ensure_jq() {
  if ! command -v jq >/dev/null 2>&1; then
    say "jq not found — installing..."
    if command -v apk >/dev/null 2>&1; then
      run "apk add --no-cache jq >/dev/null"
    else
      run "apt-get update -y >/dev/null && apt-get install -y jq >/dev/null"
    fi
  fi
}

empty_s3_prefix() {
  local bucket="$1"; local prefix="$2"
  ensure_jq

  local key_marker=""
  local ver_marker=""
  while :; do
    local args=(--bucket "$bucket" --output json --region "$AWS_REGION")
    [[ -n "$prefix" ]] && args+=(--prefix "$prefix")
    [[ -n "$key_marker" ]] && args+=(--key-marker "$key_marker")
    [[ -n "$ver_marker" ]] && args+=(--version-id-marker "$ver_marker")

    local json
    json="$(aws s3api list-object-versions "${args[@]}" || echo '{}')"

    local delFile
    delFile="$(mktemp)"
    echo '{"Objects":[' >"$delFile"

    echo "$json" | jq -c '.Versions[]? | {Key,VersionId}'       | sed 's/$/,/' >>"$delFile" || true
    echo "$json" | jq -c '.DeleteMarkers[]? | {Key,VersionId}'  | sed 's/$/,/' >>"$delFile" || true

    sed -i '$ s/,$//' "$delFile"
    echo ']}' >>"$delFile"

    if ! grep -q '"Key"' "$delFile"; then
      local trunc
      trunc="$(echo "$json" | jq -r '.IsTruncated // false')"
      if [[ "$trunc" != "true" ]]; then
        rm -f "$delFile"
        break
      fi
    else
      say "Kasuję wersje + delete-markers z s3://${bucket}/${prefix:-}"
      run "aws s3api delete-objects --bucket \"$bucket\" --delete file://$delFile --region \"$AWS_REGION\" || true"
      rm -f "$delFile"
    fi

    key_marker="$(echo "$json" | jq -r '.NextKeyMarker // empty')"
    ver_marker="$(echo "$json" | jq -r '.NextVersionIdMarker // empty')"
    [[ -z "$key_marker" && -z "$ver_marker" ]] && break
  done

  if [[ -n "$prefix" ]]; then
    say "Czyszczę niewersjonowane obiekty: s3://${bucket}/${prefix}"
    run "aws s3 rm \"s3://${bucket}/${prefix}\" --recursive --region \"$AWS_REGION\" || true"
  else
    say "Czyszczę niewersjonowane obiekty: s3://${bucket}/ (całość)"
    run "aws s3 rm \"s3://${bucket}\" --recursive --region \"$AWS_REGION\" || true"
  fi
}

say "Region: $AWS_REGION, Project tag: $PROJECT, DRY_RUN=$DRY_RUN"

say "Szukam instancji z tagiem Project=${PROJECT}"
INST_IDS=$(aws ec2 describe-instances --region "$AWS_REGION" \
  --filters "Name=tag:Project,Values=${PROJECT}" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query "Reservations[].Instances[].InstanceId" --output text || true)

if [[ -n "${INST_IDS// }" ]]; then
  say "Terminuję: ${INST_IDS}"
  run aws ec2 terminate-instances --region "$AWS_REGION" --instance-ids ${INST_IDS}
  run aws ec2 wait instance-terminated --region "$AWS_REGION" --instance-ids ${INST_IDS}
else
  say "Brak instancji do usunięcia"
fi

say "NAT GW (Name=${PROJECT}-nat)"
NAT_IDS=$(aws ec2 describe-nat-gateways --region "$AWS_REGION" \
  --filter "Name=tag:Name,Values=${PROJECT}-nat" --query "NatGateways[].NatGatewayId" --output text || true)
if [[ -n "${NAT_IDS// }" ]]; then
  for NGW in $NAT_IDS; do
    say "Usuwam NAT GW: $NGW"
    run aws ec2 delete-nat-gateway --region "$AWS_REGION" --nat-gateway-id "$NGW"
  done
  for NGW in $NAT_IDS; do
    say "Czekam na usunięcie NAT GW $NGW"
    run aws ec2 wait nat-gateway-deleted --region "$AWS_REGION" --nat-gateway-ids "$NGW"
  done
else
  say "Brak NAT GW"
fi

say "Zwalniam EIP NAT (Name=${PROJECT}-nat-eip)"
EIP_ALLOC_IDS=$(aws ec2 describe-addresses --region "$AWS_REGION" \
  --filters "Name=tag:Name,Values=${PROJECT}-nat-eip" --query "Addresses[].AllocationId" --output text || true)
for ALLOC in $EIP_ALLOC_IDS; do
  say "Release EIP: $ALLOC"
  run aws ec2 release-address --region "$AWS_REGION" --allocation-id "$ALLOC"
done

say "Route table (Name=${PROJECT}-rt-private)"
RTB_ID=$(aws ec2 describe-route-tables --region "$AWS_REGION" \
  --filters "Name=tag:Name,Values=${PROJECT}-rt-private" --query "RouteTables[0].RouteTableId" --output text || true)
if [[ "$RTB_ID" != "None" && -n "${RTB_ID// }" ]]; then
  HAS_DEFAULT=$(aws ec2 describe-route-tables --region "$AWS_REGION" --route-table-ids "$RTB_ID" \
    --query "RouteTables[0].Routes[?DestinationCidrBlock=='0.0.0.0/0'] | length(@)" --output text)
  if [[ "$HAS_DEFAULT" = "1" ]]; then
    say "Kasuję route 0.0.0.0/0 z $RTB_ID"
    run aws ec2 delete-route --region "$AWS_REGION" --route-table-id "$RTB_ID" --destination-cidr-block "0.0.0.0/0"
  fi
  ASSOC_IDS=$(aws ec2 describe-route-tables --region "$AWS_REGION" --route-table-ids "$RTB_ID" \
    --query "RouteTables[0].Associations[?Main==\`false\`].RouteTableAssociationId" --output text)
  for AID in $ASSOC_IDS; do
    say "Kasuję skojarzenie: $AID"
    run aws ec2 disassociate-route-table --region "$AWS_REGION" --association-id "$AID"
  done
  say "Kasuję route table: $RTB_ID"
  run aws ec2 delete-route-table --region "$AWS_REGION" --route-table-id "$RTB_ID"
else
  say "Brak route table"
fi

say "Subnet (Name=${PROJECT}-private)"
SUBNET_ID=$(aws ec2 describe-subnets --region "$AWS_REGION" \
  --filters "Name=tag:Name,Values=${PROJECT}-private" --query "Subnets[0].SubnetId" --output text || true)
if [[ "$SUBNET_ID" != "None" && -n "${SUBNET_ID// }" ]]; then
  say "Kasuję subnet: $SUBNET_ID"
  run aws ec2 delete-subnet --region "$AWS_REGION" --subnet-id "$SUBNET_ID"
else
  say "Brak subnetu"
fi

say "Security Group (${PROJECT}-sg)"
SG_ID=$(aws ec2 describe-security-groups --region "$AWS_REGION" \
  --filters "Name=group-name,Values=${PROJECT}-sg" --query "SecurityGroups[0].GroupId" --output text || true)
if [[ "$SG_ID" != "None" && -n "${SG_ID// }" ]]; then
  ENIS=$(aws ec2 describe-network-interfaces --region "$AWS_REGION" \
    --filters "Name=group-id,Values=${SG_ID}" --query "NetworkInterfaces[].NetworkInterfaceId" --output text || true)
  for ENI in $ENIS; do
    ATTACH_ID=$(aws ec2 describe-network-interfaces --region "$AWS_REGION" --network-interface-ids "$ENI" \
      --query "NetworkInterfaces[0].Attachment.AttachmentId" --output text || true)
    if [[ "$ATTACH_ID" != "None" && -n "${ATTACH_ID// }" ]]; then
      say "Odłączam ENI $ENI (attachment $ATTACH_ID)"
      run aws ec2 detach-network-interface --region "$AWS_REGION" --attachment-id "$ATTACH_ID" --force
    fi
    say "Kasuję ENI $ENI"
    run aws ec2 delete-network-interface --region "$AWS_REGION" --network-interface-id "$ENI"
  done

  say "Kasuję SG: $SG_ID"
  run aws ec2 delete-security-group --region "$AWS_REGION" --group-id "$SG_ID"
else
  say "Brak SG"
fi

say "EIP instancyjny (Name=${PROJECT}-eip)"
EIP_ALLOC_IDS2=$(aws ec2 describe-addresses --region "$AWS_REGION" \
  --filters "Name=tag:Name,Values=${PROJECT}-eip" --query "Addresses[].AllocationId" --output text || true)
for ALLOC in $EIP_ALLOC_IDS2; do
  say "Release EIP: $ALLOC"
  run aws ec2 release-address --region "$AWS_REGION" --allocation-id "$ALLOC"
done

say "Key Pair (${PROJECT}-key)"
run aws ec2 delete-key-pair --region "$AWS_REGION" --key-name "${PROJECT}-key" || true

IP_NAME="${PROJECT}-instance-profile"
ROLE_NAME="${PROJECT}-ec2-role"

say "IAM Instance Profile: $IP_NAME"
if aws iam get-instance-profile --instance-profile-name "$IP_NAME" >/dev/null 2>&1; then
  ROLE_IN_IP=$(aws iam get-instance-profile --instance-profile-name "$IP_NAME" \
    --query "InstanceProfile.Roles[0].RoleName" --output text)
  if [[ "$ROLE_IN_IP" != "None" && -n "${ROLE_IN_IP// }" ]]; then
    say "Remove role $ROLE_IN_IP from instance profile $IP_NAME"
    run aws iam remove-role-from-instance-profile --instance-profile-name "$IP_NAME" --role-name "$ROLE_IN_IP"
  fi
  say "Delete instance profile $IP_NAME"
  run aws iam delete-instance-profile --instance-profile-name "$IP_NAME"
fi

if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  say "Detach ALL managed policies from role $ROLE_NAME"
  ATTACHED_ARNS=$(aws iam list-attached-role-policies --role-name "$ROLE_NAME" \
    --query "AttachedPolicies[].PolicyArn" --output text || true)
  for ARN in $ATTACHED_ARNS; do
    run aws iam detach-role-policy --role-name "$ROLE_NAME" --policy-arn "$ARN" || true
  done

  say "Delete inline policies of role $ROLE_NAME (if any)"
  INLINE_NAMES=$(aws iam list-role-policies --role-name "$ROLE_NAME" \
    --query "PolicyNames[]" --output text || true)
  for PNAME in $INLINE_NAMES; do
    run aws iam delete-role-policy --role-name "$ROLE_NAME" --policy-name "$PNAME" || true
  done
fi

say "Delete custom IAM policies for project (${PROJECT}-*)"
CUSTOM_ARNS=$(aws iam list-policies --scope Local \
  --query "Policies[?starts_with(PolicyName, '${PROJECT}-')].Arn" --output text || true)
for PARN in $CUSTOM_ARNS; do
  say "Detach $PARN from role (if attached)"
  if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
    run aws iam detach-role-policy --role-name "$ROLE_NAME" --policy-arn "$PARN" || true
  fi
  say "Delete non-default versions of $PARN"
  VERS=$(aws iam list-policy-versions --policy-arn "$PARN" \
    --query "Versions[?IsDefaultVersion==\`false\`].VersionId" --output text || true)
  for V in $VERS; do
    run aws iam delete-policy-version --policy-arn "$PARN" --version-id "$V" || true
  done
  say "Delete policy $PARN"
  run aws iam delete-policy --policy-arn "$PARN" || true
done

say "Delete role $ROLE_NAME"
run aws iam delete-role --role-name "$ROLE_NAME" || true

VOL_IDS=$(aws ec2 describe-volumes --region "$AWS_REGION" \
  --filters "Name=tag:Project,Values=${PROJECT}" "Name=status,Values=available" \
  --query "Volumes[].VolumeId" --output text || true)

for V in $VOL_IDS; do
  KEEP=$(aws ec2 describe-volumes --region "$AWS_REGION" --volume-ids "$V" \
    --query "Volumes[0].Tags[?Key=='Keep'].Value | [0]" --output text)

  if [[ "$KEEP" == "true" ]]; then
    say "Pomijam wolumen $V (tag Keep=true)"
    continue
  fi

  say "Usuwam wolumen $V"
  run aws ec2 delete-volume --region "$AWS_REGION" --volume-id "$V"
done


say "Kasuję osierocone ENI z tagiem Project=${PROJECT}"
ENI_IDS=$(aws ec2 describe-network-interfaces --region "$AWS_REGION" \
  --filters "Name=tag:Project,Values=${PROJECT}" \
  --query "NetworkInterfaces[].NetworkInterfaceId" --output text || true)
for N in $ENI_IDS; do
  ATTACH_ID=$(aws ec2 describe-network-interfaces --region "$AWS_REGION" --network-interface-ids "$N" \
    --query "NetworkInterfaces[0].Attachment.AttachmentId" --output text || true)
  if [[ "$ATTACH_ID" != "None" && -n "${ATTACH_ID// }" ]]; then
    run aws ec2 detach-network-interface --region "$AWS_REGION" --attachment-id "$ATTACH_ID" --force
  fi
  run aws ec2 delete-network-interface --region "$AWS_REGION" --network-interface-id "$N" || true
done


say "=== Terraform backend S3 & DynamoDB cleanup ==="

if [[ -n "$TF_BACKEND_BUCKET" ]]; then
  if aws s3api head-bucket --bucket "$TF_BACKEND_BUCKET" --region "$AWS_REGION" 2>/dev/null; then
    if [[ -n "$TF_BACKEND_PREFIX" ]]; then
      say "Opróżniam prefix s3://${TF_BACKEND_BUCKET}/${TF_BACKEND_PREFIX}"
      empty_s3_prefix "$TF_BACKEND_BUCKET" "$TF_BACKEND_PREFIX"
      say "Prefiks wyczyszczony. Bucket zostaje."
    else
      say "Opróżniam CAŁY bucket s3://${TF_BACKEND_BUCKET}"
      empty_s3_prefix "$TF_BACKEND_BUCKET" ""
      if [[ "$TF_BACKEND_DELETE_BUCKET" == "true" ]]; then
        say "Usuwam bucket s3://${TF_BACKEND_BUCKET}"
        run "aws s3api delete-bucket --bucket \"$TF_BACKEND_BUCKET\" --region \"$AWS_REGION\" || true"
      else
        say "TF_BACKEND_DELETE_BUCKET=false → bucket zostaje (pusty)."
      fi
    fi
  else
    say "Bucket s3://${TF_BACKEND_BUCKET} nie istnieje — pomijam."
  fi
else
  say "TF_BACKEND_BUCKET nie ustawiony — pomijam S3 cleanup."
fi

if [[ -n "$TF_STATE_LOCK_TABLE" ]]; then
  if aws dynamodb describe-table --table-name "$TF_STATE_LOCK_TABLE" --region "$AWS_REGION" >/dev/null 2>&1; then
    say "Kasuję tabelę locków DynamoDB: ${TF_STATE_LOCK_TABLE}"
    run "aws dynamodb delete-table --table-name \"$TF_STATE_LOCK_TABLE\" --region \"$AWS_REGION\""
  else
    say "Tabela DynamoDB ${TF_STATE_LOCK_TABLE} nie istnieje — pomijam."
  fi
else
  say "TF_STATE_LOCK_TABLE nie ustawiony — pomijam DynamoDB cleanup."
fi

say "CLEANUP — DONE."

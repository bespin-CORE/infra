output "vpn_gateway_id" {
  value = aws_vpn_gateway.this.id
}

output "vpn_connection_ids" {
  value = { for k, c in aws_vpn_connection.gcp : k => c.id }
}

# GCP 로 넘길 값 (envs/gcp-prod 버킷 tfvars 의 vpn_aws_tunnels). PSK 는 넣지 않음
# - 순서 [a1, a2, b1, b2] = GCP 외부 VPN 게이트웨이 인터페이스 0~3
output "tunnels_for_gcp" {
  description = "GCP aws_tunnels 입력 (outside_ip·vgw_inside_ip·cgw_inside_ip)"
  value = flatten([
    for k in sort(keys(aws_vpn_connection.gcp)) : [
      {
        outside_ip    = aws_vpn_connection.gcp[k].tunnel1_address
        vgw_inside_ip = aws_vpn_connection.gcp[k].tunnel1_vgw_inside_address
        cgw_inside_ip = aws_vpn_connection.gcp[k].tunnel1_cgw_inside_address
      },
      {
        outside_ip    = aws_vpn_connection.gcp[k].tunnel2_address
        vgw_inside_ip = aws_vpn_connection.gcp[k].tunnel2_vgw_inside_address
        cgw_inside_ip = aws_vpn_connection.gcp[k].tunnel2_cgw_inside_address
      },
    ]
  ])
}

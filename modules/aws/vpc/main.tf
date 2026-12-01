resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(local.tags, { Name = local.names["vpc"] })
}

resource "aws_subnet" "this" {
  for_each = local.subnets

  vpc_id                  = aws_vpc.main.id
  availability_zone       = each.value.az
  cidr_block              = var.subnet_cidrs[each.key]
  map_public_ip_on_launch = false

  tags = merge(local.tags, each.value.extra_tags, {
    Name = local.names["sub_${each.key}"]
    tier = each.value.tier
  })
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = merge(local.tags, { Name = local.names["igw"] })
}

# enable_nat=false 여도 유지 (EIP를 지우면 같은 공인 IP를 다시 받을 수 없음)
resource "aws_eip" "nat" {
  for_each = local.azs

  domain = "vpc"
  tags   = merge(local.tags, { Name = local.names["eip_nat_${each.key}"] })
}

resource "aws_nat_gateway" "this" {
  for_each = var.enable_nat ? local.azs : {}

  allocation_id = aws_eip.nat[each.key].id
  subnet_id     = aws_subnet.this["pub_${each.key}"].id
  private_ip    = var.nat_private_ips[each.key]
  tags          = merge(local.tags, { Name = local.names["nat_${each.key}"] })

  depends_on = [aws_internet_gateway.main]
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = merge(local.tags, { Name = local.names["rt_pub"] })
}

resource "aws_route_table" "app" {
  for_each = local.azs

  vpc_id = aws_vpc.main.id

  # 속성(=) 형식: dynamic 블록은 0개일 때 기존 경로를 지우지 않아 blackhole 이 남음
  route = var.enable_nat ? [{
    cidr_block                 = "0.0.0.0/0"
    nat_gateway_id             = aws_nat_gateway.this[each.key].id
    carrier_gateway_id         = null
    core_network_arn           = null
    destination_prefix_list_id = null
    egress_only_gateway_id     = null
    gateway_id                 = null
    ipv6_cidr_block            = null
    local_gateway_id           = null
    network_interface_id       = null
    odb_network_arn            = null
    transit_gateway_id         = null
    vpc_endpoint_id            = null
    vpc_peering_connection_id  = null
  }] : []

  tags = merge(local.tags, { Name = local.names["rt_app_${each.key}"] })
}

resource "aws_route_table" "db" {
  vpc_id = aws_vpc.main.id
  tags   = merge(local.tags, { Name = local.names["rt_db"], tier = "db" })
}

resource "aws_route_table_association" "public" {
  for_each = local.azs

  subnet_id      = aws_subnet.this["pub_${each.key}"].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "app" {
  for_each = local.azs

  subnet_id      = aws_subnet.this["app_${each.key}"].id
  route_table_id = aws_route_table.app[each.key].id
}

resource "aws_route_table_association" "db" {
  for_each = local.azs

  subnet_id      = aws_subnet.this["db_${each.key}"].id
  route_table_id = aws_route_table.db.id
}

resource "aws_security_group" "mgmt" {
  name        = local.names["sg_mgmt"]
  description = "mgmt ec2 - ssm only, no inbound"
  vpc_id      = aws_vpc.main.id
  tags        = merge(local.tags, { Name = local.names["sg_mgmt"] })
}

resource "aws_vpc_security_group_egress_rule" "mgmt_all" {
  security_group_id = aws_security_group.mgmt.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
  description       = "all outbound (SSM, ECR, EKS API, S3)"
  tags              = merge(local.tags, { Name = "${local.names["sg_mgmt"]}-egress-all" })
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "mgmt" {
  name               = local.names["iam_mgmt"]
  description        = "VetCore mgmt EC2 (SSM, kubectl, ECR push)"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = merge(local.tags, { Name = local.names["iam_mgmt"] })
}

data "aws_iam_policy_document" "mgmt_eks" {
  statement {
    actions   = ["eks:DescribeCluster", "eks:ListClusters"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "mgmt_eks" {
  name   = "EksDescribeCluster"
  role   = aws_iam_role.mgmt.id
  policy = data.aws_iam_policy_document.mgmt_eks.json
}

resource "aws_iam_role_policy_attachment" "mgmt" {
  for_each = toset(concat(
    ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"],
    var.mgmt_extra_managed_policy_arns,
  ))

  role       = aws_iam_role.mgmt.name
  policy_arn = each.value
}

resource "aws_iam_instance_profile" "mgmt" {
  name = local.names["iam_mgmt"]
  role = aws_iam_role.mgmt.name
  tags = merge(local.tags, { Name = local.names["iam_mgmt"] })
}

data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

resource "aws_instance" "mgmt" {
  count = var.enable_mgmt_ec2 ? 1 : 0

  ami                         = data.aws_ssm_parameter.al2023_ami.value
  instance_type               = var.mgmt_instance_type
  subnet_id                   = aws_subnet.this["app_2a"].id
  vpc_security_group_ids      = [aws_security_group.mgmt.id]
  iam_instance_profile        = aws_iam_instance_profile.mgmt.name
  associate_public_ip_address = false
  user_data                   = var.mgmt_user_data
  user_data_replace_on_change = false

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_type           = "gp3"
    volume_size           = var.mgmt_root_volume_size_gb
    encrypted             = true
    delete_on_termination = true
  }

  tags        = merge(local.tags, { Name = local.names["ec2_mgmt"] })
  volume_tags = merge(local.tags, { Name = local.names["ec2_mgmt"] })

  lifecycle {
    ignore_changes = [ami, user_data]
  }

  # NAT 경로(퍼블릭·앱 라우팅)와 SG 아웃바운드가 있어야 SSM 등록·도구 설치가 됨
  depends_on = [
    aws_route_table_association.app,
    aws_route_table_association.public,
    aws_vpc_security_group_egress_rule.mgmt_all,
  ]
}

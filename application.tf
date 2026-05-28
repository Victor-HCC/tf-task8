locals {
  common_tags = {
    Terraform = "true"
    Project   = var.project_id
  }

  launch_template_name  = "${var.project_id}-template"
  asg_name              = "${var.project_id}-asg"
  alb_name              = "${var.project_id}-loadbalancer"
  target_group_name     = "${var.project_id}-tg"
  key_pair_name         = "${var.project_id}-keypair"
  instance_profile_name = "${var.project_id}-instance_profile"
  ec2_sg_name           = "${var.project_id}-ec2_sg"
  http_sg_name          = "${var.project_id}-http_sg"
  lb_sg_name            = "${var.project_id}-sglb"
}

# --- Fetch existing security groups ---

data "aws_security_group" "ec2_sg" {
  filter {
    name   = "group-name"
    values = [local.ec2_sg_name]
  }
}

data "aws_security_group" "http_sg" {
  filter {
    name   = "group-name"
    values = [local.http_sg_name]
  }
}

data "aws_security_group" "lb_sg" {
  filter {
    name   = "group-name"
    values = [local.lb_sg_name]
  }
}

# --- Fetch existing IAM instance profile ---

data "aws_iam_instance_profile" "this" {
  name = local.instance_profile_name
}

# --- Fetch Amazon Linux 2023 AMI dynamically ---

data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# --- Launch Template ---

resource "aws_launch_template" "this" {
  name          = local.launch_template_name
  image_id      = data.aws_ami.amazon_linux_2023.id
  instance_type = var.instance_type
  key_name      = local.key_pair_name

  iam_instance_profile {
    name = data.aws_iam_instance_profile.this.name
  }

  network_interfaces {
    security_groups             = [data.aws_security_group.ec2_sg.id, data.aws_security_group.http_sg.id]
    delete_on_termination       = true
    associate_public_ip_address = true
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "optional"
  }

  user_data = base64encode(<<-EOF
    #!/bin/bash
    yum update -y
    yum install -y httpd jq
    systemctl enable httpd
    systemctl start httpd

    TOKEN=$(curl -s -X PUT "http://169.254.169.254/latest/api/token" \
      -H "X-aws-ec2-metadata-token-ttl-seconds: 21600")

    INSTANCE_ID=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
      http://169.254.169.254/latest/meta-data/instance-id)

    PRIVATE_IP=$(curl -s -H "X-aws-ec2-metadata-token: $TOKEN" \
      http://169.254.169.254/latest/meta-data/local-ipv4)

    cat > /var/www/html/index.html <<HTML
    <html>
      <body>
        <h1>Instance ID: $INSTANCE_ID</h1>
        <h1>Private IP: $PRIVATE_IP</h1>
      </body>
    </html>
    HTML
  EOF
  )

  tags = local.common_tags
}

# --- Target Group ---

resource "aws_lb_target_group" "this" {
  name     = local.target_group_name
  port     = 80
  protocol = "HTTP"
  vpc_id   = var.vpc_id

  health_check {
    path                = "/"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 2
  }

  tags = local.common_tags
}

# --- Application Load Balancer ---

resource "aws_lb" "this" {
  name               = local.alb_name
  internal           = false
  load_balancer_type = "application"
  security_groups    = [data.aws_security_group.lb_sg.id]
  subnets            = var.public_subnet_ids

  tags = local.common_tags
}

# --- ALB Listener ---

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this.arn
  }

  tags = local.common_tags
}

# --- Auto Scaling Group ---

resource "aws_autoscaling_group" "this" {
  name                = local.asg_name
  desired_capacity    = var.asg_desired_capacity
  min_size            = var.asg_min_size
  max_size            = var.asg_max_size
  vpc_zone_identifier = var.asg_subnet_ids

  launch_template {
    id      = aws_launch_template.this.id
    version = "$Latest"
  }

  lifecycle {
    ignore_changes = [load_balancers, target_group_arns]
  }

  tag {
    key                 = "Terraform"
    value               = "true"
    propagate_at_launch = true
  }

  tag {
    key                 = "Project"
    value               = var.project_id
    propagate_at_launch = true
  }
}

# --- Attach ASG to Target Group ---

resource "aws_autoscaling_attachment" "this" {
  autoscaling_group_name = aws_autoscaling_group.this.id
  lb_target_group_arn    = aws_lb_target_group.this.arn
}
aws_region           = "eu-west-1"
project_id           = "cmtr-a7qm9ixv"
instance_type        = "t3.micro"
asg_desired_capacity = 2
asg_min_size         = 1
asg_max_size         = 2

# Replace with subnet IDs from the pre-created environment
vpc_id             = "vpc-0842b954cee62308d"
public_subnet_ids  = ["subnet-0a39edabd8ff5101e", "subnet-02c5f63df23cbf395"]
private_subnet_ids = ["subnet-0b9d5681918db65c8", "subnet-0bf81639ea3ab8eaa"]
asg_subnet_ids     = ["subnet-0a39edabd8ff5101e", "subnet-02c5f63df23cbf395"]
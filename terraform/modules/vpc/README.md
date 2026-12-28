VPC Terraform Module
====================

Overview
--------

This reusable Terraform module provisions the network foundation for the Linkly platform in AWS.

It creates a VPC across three Availability Zones, with public and private subnets in each AZ. Public subnets use an Internet Gateway for internet connectivity, while private subnets route outbound traffic through a Regional NAT Gateway.

Resources created
-----------------

- One VPC.
- Three public subnets and three private subnets.
- One Internet Gateway.
- One Regional NAT Gateway with three Elastic IP addresses.
- One public route table shared across the public subnets.
- One private route table shared across the private subnets.
- Route table associations for all six subnets.

Network routing
---------------

**Public subnets**
- Automatically assign public IP addresses to launched instances.
- Route outbound internet traffic (`0.0.0.0/0`) through the Internet Gateway.

**Private subnets**
- Do not automatically assign public IP addresses.
- Route outbound internet traffic (`0.0.0.0/0`) through the Regional NAT Gateway.
- Can access external services without requiring public IP addresses.

Regional NAT Gateway
--------------------

The module uses one Regional NAT Gateway with three Elastic IP addresses, associated with the three configured Availability Zones.

This avoids managing three separate zonal NAT Gateway resources while providing regional NAT functionality.

The NAT Gateway and associated data processing incur additional AWS costs.

Module inputs
-------------

| Input | Description |
|---|---|
| `vpc_cidr` | CIDR range for the VPC |
| `vpc_name` | Name used for the VPC and resource tags |
| `aws_region` | AWS region |
| `availability_zones` | Three Availability Zones |
| `public_subnet_cidrs` | CIDR ranges for public subnets |
| `private_subnet_cidrs` | CIDR ranges for private subnets |

Module outputs
--------------

| Output | Description |
|---|---|
| `vpc_id` | ID of the created VPC |
| `public_subnet_ids` | IDs of the three public subnets |
| `private_subnet_ids` | IDs of the three private subnets |

These outputs allow other Terraform modules, such as the EKS module, to reference the VPC and private subnets.

Usage
-----

The platform calls this module from [main.tf](../../platform/main.tf).

```hcl
module "vpc" {
  source               = "../modules/vpc"
  vpc_name             = var.vpc_name
  vpc_cidr             = var.vpc_cidr
  aws_region           = var.aws_region
  availability_zones   = var.availability_zones
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
}
```

Validation
----------

The module is checked using:

- Terraform formatting (`terraform fmt`).
- Terraform validation (`terraform validate`).
- TFLint.
- Terraform plan review.
- Network connectivity and routing verification.

Cost considerations
-------------------

The Regional NAT Gateway and associated Elastic IP addresses incur costs. Data processing and network traffic should also be considered.

The networking design aims to provide a three-AZ foundation while keeping infrastructure costs manageable for the Linkly platform.

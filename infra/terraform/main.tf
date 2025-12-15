# Oracle Cloud Infrastructure - OKE Cluster
# Terraform configuration for uk-london-1 region

terraform {
  required_version = ">= 1.0.0"
  
  required_providers {
    oci = {
      source  = "oracle/oci"
      version = ">= 5.0.0"
    }
  }
}

# Variables
variable "compartment_id" {
  description = "OCI Compartment OCID"
  type        = string
}

variable "region" {
  description = "OCI Region"
  type        = string
  default     = "uk-london-1"
}

variable "cluster_name" {
  description = "Name of the OKE cluster"
  type        = string
  default     = "oracle-demo-cluster"
}

variable "kubernetes_version" {
  description = "Kubernetes version"
  type        = string
  default     = "v1.34.1"
}

variable "node_pool_size" {
  description = "Number of nodes in the node pool"
  type        = number
  default     = 2
}

variable "node_shape" {
  description = "Shape for worker nodes"
  type        = string
  default     = "VM.Standard.E4.Flex"
}

variable "node_ocpus" {
  description = "Number of OCPUs for flex shape"
  type        = number
  default     = 2
}

variable "node_memory_gb" {
  description = "Memory in GB for flex shape"
  type        = number
  default     = 16
}

# Provider configuration
provider "oci" {
  region = var.region
}

# Data sources
data "oci_identity_availability_domains" "ads" {
  compartment_id = var.compartment_id
}

data "oci_core_services" "all_services" {
  filter {
    name   = "name"
    values = ["All .* Services In Oracle Services Network"]
    regex  = true
  }
}

# Get available OKE node source images for the specific shape
data "oci_containerengine_node_pool_option" "node_pool_option" {
  node_pool_option_id = "all"
  compartment_id      = var.compartment_id
}

# Get OKE-optimized images that are compatible with the target shape
data "oci_core_images" "oke_node_images" {
  compartment_id           = var.compartment_id
  shape                    = var.node_shape
  operating_system         = "Oracle Linux"
  operating_system_version = "8"
  sort_by                  = "TIMECREATED"
  sort_order               = "DESC"
  state                    = "AVAILABLE"
}

locals {
  # Use the latest Oracle Linux 8 image compatible with the node shape
  oke_image_id = data.oci_core_images.oke_node_images.images[0].id
}

# VCN
resource "oci_core_vcn" "oke_vcn" {
  compartment_id = var.compartment_id
  display_name   = "oke-vcn-${var.cluster_name}"
  cidr_blocks    = ["10.0.0.0/16"]
  dns_label      = "okevcn"
}

# Internet Gateway
resource "oci_core_internet_gateway" "oke_igw" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.oke_vcn.id
  display_name   = "oke-internet-gateway"
  enabled        = true
}

# NAT Gateway
resource "oci_core_nat_gateway" "oke_nat" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.oke_vcn.id
  display_name   = "oke-nat-gateway"
}

# Service Gateway (for Oracle ADB connectivity)
resource "oci_core_service_gateway" "oke_sgw" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.oke_vcn.id
  display_name   = "oke-service-gateway"
  
  services {
    service_id = data.oci_core_services.all_services.services[0].id
  }
}

# Public Route Table
resource "oci_core_route_table" "public_rt" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.oke_vcn.id
  display_name   = "oke-public-rt"
  
  route_rules {
    destination       = "0.0.0.0/0"
    network_entity_id = oci_core_internet_gateway.oke_igw.id
  }
}

# Private Route Table (workers can reach ADB via Service Gateway)
resource "oci_core_route_table" "private_rt" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.oke_vcn.id
  display_name   = "oke-private-rt"
  
  route_rules {
    destination       = "0.0.0.0/0"
    network_entity_id = oci_core_nat_gateway.oke_nat.id
  }
  
  route_rules {
    destination       = data.oci_core_services.all_services.services[0].cidr_block
    destination_type  = "SERVICE_CIDR_BLOCK"
    network_entity_id = oci_core_service_gateway.oke_sgw.id
  }
}

# Security List for Worker Nodes
resource "oci_core_security_list" "worker_seclist" {
  compartment_id = var.compartment_id
  vcn_id         = oci_core_vcn.oke_vcn.id
  display_name   = "oke-worker-seclist"
  
  # Ingress rules
  ingress_security_rules {
    protocol    = "all"
    source      = "10.0.10.0/24"
    description = "Allow all traffic between workers"
  }
  
  ingress_security_rules {
    protocol = "6" # TCP
    source   = "10.0.0.0/28"
    tcp_options {
      min = 10250
      max = 10250
    }
    description = "K8s API to kubelet"
  }
  
  ingress_security_rules {
    protocol = "6"
    source   = "10.0.0.0/28"
    tcp_options {
      min = 12250
      max = 12250
    }
    description = "K8s control plane to worker"
  }
  
  ingress_security_rules {
    protocol = "6"
    source   = "10.0.1.0/24"
    tcp_options {
      min = 30000
      max = 32767
    }
    description = "NodePort from LB subnet"
  }
  
  # Egress rules
  egress_security_rules {
    protocol    = "all"
    destination = "0.0.0.0/0"
    description = "Allow all outbound"
  }
}

# K8s Endpoint Subnet (public)
resource "oci_core_subnet" "k8s_endpoint_subnet" {
  compartment_id    = var.compartment_id
  vcn_id            = oci_core_vcn.oke_vcn.id
  display_name      = "oke-k8s-endpoint-subnet"
  cidr_block        = "10.0.0.0/28"
  route_table_id    = oci_core_route_table.public_rt.id
  security_list_ids = [oci_core_vcn.oke_vcn.default_security_list_id]
  dns_label         = "k8sapi"
}

# Load Balancer Subnet (public)
resource "oci_core_subnet" "lb_subnet" {
  compartment_id    = var.compartment_id
  vcn_id            = oci_core_vcn.oke_vcn.id
  display_name      = "oke-lb-subnet"
  cidr_block        = "10.0.1.0/24"
  route_table_id    = oci_core_route_table.public_rt.id
  security_list_ids = [oci_core_vcn.oke_vcn.default_security_list_id]
  dns_label         = "lb"
}

# Worker Node Subnet (private)
resource "oci_core_subnet" "worker_subnet" {
  compartment_id             = var.compartment_id
  vcn_id                     = oci_core_vcn.oke_vcn.id
  display_name               = "oke-worker-subnet"
  cidr_block                 = "10.0.10.0/24"
  route_table_id             = oci_core_route_table.private_rt.id
  security_list_ids          = [oci_core_security_list.worker_seclist.id]
  prohibit_public_ip_on_vnic = true
  dns_label                  = "workers"
}

# OKE Cluster
resource "oci_containerengine_cluster" "oke_cluster" {
  compartment_id     = var.compartment_id
  name               = var.cluster_name
  vcn_id             = oci_core_vcn.oke_vcn.id
  kubernetes_version = var.kubernetes_version
  
  endpoint_config {
    is_public_ip_enabled = true
    subnet_id            = oci_core_subnet.k8s_endpoint_subnet.id
  }
  
  options {
    service_lb_subnet_ids = [oci_core_subnet.lb_subnet.id]
  }
}

# Node Pool
resource "oci_containerengine_node_pool" "node_pool" {
  compartment_id     = var.compartment_id
  cluster_id         = oci_containerengine_cluster.oke_cluster.id
  name               = "pool1"
  kubernetes_version = var.kubernetes_version
  node_shape         = var.node_shape
  
  node_shape_config {
    ocpus         = var.node_ocpus
    memory_in_gbs = var.node_memory_gb
  }
  
  node_source_details {
    source_type = "IMAGE"
    image_id    = local.oke_image_id
  }
  
  node_config_details {
    size = var.node_pool_size
    
    placement_configs {
      availability_domain = data.oci_identity_availability_domains.ads.availability_domains[0].name
      subnet_id           = oci_core_subnet.worker_subnet.id
    }
  }
}

# Outputs
output "cluster_id" {
  description = "OKE Cluster OCID"
  value       = oci_containerengine_cluster.oke_cluster.id
}

output "vcn_id" {
  description = "VCN OCID"
  value       = oci_core_vcn.oke_vcn.id
}

output "kubeconfig_command" {
  description = "Command to get kubeconfig"
  value       = "oci ce cluster create-kubeconfig --cluster-id ${oci_containerengine_cluster.oke_cluster.id} --file $HOME/.kube/config --region ${var.region} --token-version 2.0.0 --kube-endpoint PUBLIC_ENDPOINT"
}

output "worker_subnet_id" {
  description = "Worker subnet OCID (use this for ADB Network Security Groups)"
  value       = oci_core_subnet.worker_subnet.id
}

output "worker_subnet_cidr" {
  description = "Worker subnet CIDR (allow this in ADB NSG)"
  value       = oci_core_subnet.worker_subnet.cidr_block
}

output "nat_gateway_public_ip" {
  description = "NAT Gateway public IP - Add this to Oracle DB ACL for worker node access"
  value       = oci_core_nat_gateway.oke_nat.nat_ip
}

output "node_pool_id" {
  description = "Node Pool OCID"
  value       = oci_containerengine_node_pool.node_pool.id
}

output "db_acl_instructions" {
  description = "Instructions for DB ACL configuration"
  value       = <<-EOT
    
    ============================================
    ORACLE DATABASE ACL CONFIGURATION
    ============================================
    
    Add this IP to your Oracle Autonomous Database ACL:
    
    NAT Gateway IP: ${oci_core_nat_gateway.oke_nat.nat_ip}
    
    This is the public IP that all worker nodes use for
    outbound connections (including to Oracle ADB).
    
    In OCI Console:
    1. Go to Autonomous Database → Your DB
    2. Network → Access control list → Edit
    3. Add IP: ${oci_core_nat_gateway.oke_nat.nat_ip}
    
    ============================================
  EOT
}


variable "subscription_id" {
  description = "Your Azure subscription ID"
  type        = string
}

variable "my_ip" {
  description = "The public IP address of your home internet. Only this address can use SSH."
  type        = string

  validation {
    condition     = can(cidrhost("${var.my_ip}/32", 0))
    error_message = "Enter one IPv4 address, such as 203.0.113.7."
  }
}

variable "ssh_public_key" {
  description = "The line from the .pub file of your SSH key"
  type        = string
}

variable "location" {
  description = "The Azure region"
  type        = string
  default     = "indonesiacentral"
}

variable "main_size" {
  description = "Size of the main server"
  type        = string
  default     = "Standard_B2ats_v2"
}

variable "backup_size" {
  description = "Size of the backup server"
  type        = string
  default     = "Standard_B2ats_v2"
}

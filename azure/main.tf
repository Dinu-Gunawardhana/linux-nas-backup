terraform {
  required_version = ">= 1.6"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.0"
    }
  }
}

provider "azurerm" {
  features {}
  subscription_id = var.subscription_id
}

locals {
  servers = {
    main = {
      size        = var.main_size
      ip          = "10.20.1.10"
      disk_gb     = 16
      label       = "nas-data"
      folder      = "/srv/nas"
      backup_user = ""
    }
    backup = {
      size        = var.backup_size
      ip          = "10.20.1.20"
      disk_gb     = 32
      label       = "nas-backup"
      folder      = "/srv/backup"
      backup_user = "nasbackup"
    }
  }
}

resource "azurerm_resource_group" "nas" {
  name     = "rg-linux-nas"
  location = var.location
}

# ---------- Network ----------

resource "azurerm_virtual_network" "nas" {
  name                = "nas-network"
  location            = azurerm_resource_group.nas.location
  resource_group_name = azurerm_resource_group.nas.name
  address_space       = ["10.20.0.0/16"]
}

resource "azurerm_subnet" "nas" {
  name                 = "servers"
  resource_group_name  = azurerm_resource_group.nas.name
  virtual_network_name = azurerm_virtual_network.nas.name
  address_prefixes     = ["10.20.1.0/24"]

  # The backup server has no public address, so this keeps it off the internet completely.
  default_outbound_access_enabled = false
}

resource "azurerm_public_ip" "main" {
  name                = "nas-main-ip"
  location            = azurerm_resource_group.nas.location
  resource_group_name = azurerm_resource_group.nas.name
  allocation_method   = "Static"
  sku                 = "Standard"
}

resource "azurerm_network_interface" "server" {
  for_each = local.servers

  name                = "nas-${each.key}-nic"
  location            = azurerm_resource_group.nas.location
  resource_group_name = azurerm_resource_group.nas.name

  ip_configuration {
    name                          = "internal"
    subnet_id                     = azurerm_subnet.nas.id
    private_ip_address_allocation = "Static"
    private_ip_address            = each.value.ip
    public_ip_address_id          = each.key == "main" ? azurerm_public_ip.main.id : null
  }
}

# ---------- Firewall ----------
# Main server: SSH from your home only.
# Backup server: SSH from the main server only.

resource "azurerm_network_security_group" "server" {
  for_each = local.servers

  name                = "nas-${each.key}-firewall"
  location            = azurerm_resource_group.nas.location
  resource_group_name = azurerm_resource_group.nas.name

  security_rule {
    name                       = "allow-ssh"
    priority                   = 100
    direction                  = "Inbound"
    access                     = "Allow"
    protocol                   = "Tcp"
    source_address_prefix      = each.key == "main" ? var.my_ip : local.servers.main.ip
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "22"
  }

  security_rule {
    name                       = "deny-everything-else"
    priority                   = 200
    direction                  = "Inbound"
    access                     = "Deny"
    protocol                   = "*"
    source_address_prefix      = "*"
    source_port_range          = "*"
    destination_address_prefix = "*"
    destination_port_range     = "*"
  }
}

resource "azurerm_network_interface_security_group_association" "server" {
  for_each = local.servers

  network_interface_id      = azurerm_network_interface.server[each.key].id
  network_security_group_id = azurerm_network_security_group.server[each.key].id
}

# ---------- Servers and disks ----------

resource "azurerm_linux_virtual_machine" "server" {
  for_each = local.servers

  name                  = "nas-${each.key}"
  location              = azurerm_resource_group.nas.location
  resource_group_name   = azurerm_resource_group.nas.name
  size                  = each.value.size
  admin_username        = "azureuser"
  network_interface_ids = [azurerm_network_interface.server[each.key].id]

  admin_ssh_key {
    username   = "azureuser"
    public_key = var.ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "StandardSSD_LRS"
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-26_04-lts"
    sku       = "server"
    version   = "latest"
  }

  custom_data = base64encode(templatefile("${path.module}/first-start.sh.tftpl", {
    label       = each.value.label
    folder      = each.value.folder
    backup_user = each.value.backup_user
  }))
}

resource "azurerm_managed_disk" "extra" {
  for_each = local.servers

  name                 = "nas-${each.key}-disk"
  location             = azurerm_resource_group.nas.location
  resource_group_name  = azurerm_resource_group.nas.name
  storage_account_type = "StandardSSD_LRS"
  create_option        = "Empty"
  disk_size_gb         = each.value.disk_gb
}

resource "azurerm_virtual_machine_data_disk_attachment" "extra" {
  for_each = local.servers

  managed_disk_id    = azurerm_managed_disk.extra[each.key].id
  virtual_machine_id = azurerm_linux_virtual_machine.server[each.key].id
  lun                = 10
  caching            = "None"
}

output "main_server_address" {
  description = "The public IP address of the main server"
  value       = azurerm_public_ip.main.ip_address
}

# ============================================================================
# vNIOS on Microsoft Azure.
#
# Following vNIOS for Azure best practices, this module:
#   - Sizes the VM per the vNIOS Azure matrix (Dsv5 / Esv5 families)
#   - Uses Premium_LRS SSD disks by default (vNIOS requires SSD storage)
#   - Allocates 2 NICs (MGMT, LAN1) or 3 when ha_enabled (adds HA)
#   - Uses a user-assigned Managed Identity for the HA floating-IP pattern
#     (NIOS calls Azure API to reassign the secondary IP config on failover)
#   - Attaches a separate reporting data disk on role = "reporting"
#   - Renders #infoblox-config via yamlencode and passes it as custom_data
#     (base64-encoded per Azure's cloud-init contract)
#   - Enforces the contract-level preconditions
#
# PREREQUISITES:
#   1. Accept the Azure Marketplace vNIOS agreement once per subscription via
#      azurerm_marketplace_agreement (one-shot, not in this module since it's
#      subscription-scoped and should not be repeated per node).
#   2. For HA: the caller passes a user-assigned Managed Identity via
#      var.user_assigned_identity_ids, with VM Contributor (or tighter) on
#      the NIC resources so NIOS can float the secondary IP.
# ============================================================================

locals {
  # Model → VM size. Dsv5 (Intel) for general-purpose; Esv5 (high-memory)
  # for IB-V1526 / IB-V2326 / IB-V4126 / IB-V5005 where RAM > CPU count * 4 GiB.
  model_to_vm_size = {
    "IB-V926"  = "Standard_D8s_v5"
    "IB-V1516" = "Standard_D16s_v5"
    "IB-V1526" = "Standard_E16s_v5"
    "IB-V2326" = "Standard_E32s_v5"
    "IB-V4126" = "Standard_E48s_v5"
    "IB-V5005" = "Standard_E16s_v5"
    "IB-V1425" = "Standard_D8s_v5"
    "IB-V2225" = "Standard_D16s_v5"
    "IB-V4025" = "Standard_E16s_v5"
    "TE-V1425" = "Standard_D8s_v5"
    "TE-V2225" = "Standard_D16s_v5"
    "TE-V4025" = "Standard_E16s_v5"
    "CP-V1405" = "Standard_D8s_v5"
    "CP-V2205" = "Standard_D16s_v5"
    "CP-V4005" = "Standard_E16s_v5"
  }

  model_default_disk_gb = {
    "IB-V926"  = 250
    "IB-V1516" = 250
    "IB-V1526" = 250
    "IB-V2326" = 250
    "IB-V4126" = 500
    "IB-V5005" = 250
    "IB-V1425" = 250
    "IB-V2225" = 250
    "IB-V4025" = 250
    "TE-V1425" = 250
    "TE-V2225" = 250
    "TE-V4025" = 250
    "CP-V1405" = 500
    "CP-V2205" = 500
    "CP-V4005" = 500
  }

  vm_size = var.vm_size_override == "" ? lookup(local.model_to_vm_size, var.model, "Standard_D16s_v5") : var.vm_size_override
  disk_gb = var.disk_size_gb > 0 ? var.disk_size_gb : lookup(local.model_default_disk_gb, var.model, 250)

  reporting_data_volume_gb = (
    var.reporting_data_volume_gb > 0 ? var.reporting_data_volume_gb :
    var.role != "reporting" ? 0 :
    var.model == "IB-V5005" ? 1000 :
    500
  )

  licensing_mode_flex   = contains(["flex", "flex_msp"], var.licensing_mode)
  flex_activation_token = var.licensing_mode == "flex_msp" ? "flex_grid_ms" : "flex_grid"

  effective_temp_licenses = (
    length(var.temp_licenses) > 0 ? var.temp_licenses :
    var.role == "reporting" ? ["nios", "reporting"] :
    !local.licensing_mode_flex ? ["nios", "enterprise", "dns", "dhcp", "cloud"] :
    var.role == "gm" ? ["nios", "enterprise", local.flex_activation_token] :
    ["nios", "enterprise"]
  )

  is_gm = var.role == "gm" && var.gridmaster_ip_addr == ""

  user_data_config = merge(
    {
      remote_console_enabled = "y"
      default_admin_password = var.admin_password
    },
    local.licensing_mode_flex ? { hardware_type = "IB-FLEX" } : {},
    {
      temp_license = join(" ", concat(["nios", var.model], [for t in local.effective_temp_licenses : t if t != "nios"]))
    },
    length(var.ntp_servers) > 0 ? { ntp_servers = var.ntp_servers } : {},
    local.is_gm ? {} : {
      gridmaster = merge(
        { ip_addr = var.gridmaster_ip_addr },
        var.grid_shared_secret != "" ? { token = var.grid_shared_secret } : {},
        var.grid_master_certificate != "" ? { certificate = var.grid_master_certificate } : {},
        var.grid_join_interface != "lan1" ? { join_intf = var.grid_join_interface } : {},
      )
    },
  )

  user_data_blob  = "#infoblox-config\n${yamlencode(local.user_data_config)}"
  vm_display_name = "${var.pop_name}-${var.name}"

  common_tags = merge(var.tags, {
    "nios-pop"            = var.pop_name
    "nios-role"           = var.role
    "nios-model"          = var.model
    "nios-module"         = "grid_node"
    "nios-services"       = join(",", var.services)
    "nios-licensing-mode" = var.licensing_mode
  })
}

# ---------------------------------------------------------------------------
# NICs.
# ---------------------------------------------------------------------------

resource "azurerm_network_interface" "mgmt" {
  name                           = "${local.vm_display_name}-mgmt"
  location                       = var.location
  resource_group_name            = var.resource_group_name
  accelerated_networking_enabled = var.enable_accelerated_networking
  tags                           = merge(local.common_tags, { "nios-iface" = "mgmt" })

  ip_configuration {
    name                          = "primary"
    subnet_id                     = var.mgmt_subnet_id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_network_interface" "lan1" {
  name                           = "${local.vm_display_name}-lan1"
  location                       = var.location
  resource_group_name            = var.resource_group_name
  accelerated_networking_enabled = var.enable_accelerated_networking
  ip_forwarding_enabled          = true # NIOS may source on secondary IPs
  tags                           = merge(local.common_tags, { "nios-iface" = "lan1" })

  ip_configuration {
    name                          = "primary"
    subnet_id                     = var.data_subnet_id
    private_ip_address_allocation = "Dynamic"
  }
}

resource "azurerm_network_interface" "ha" {
  count                          = var.ha_enabled ? 1 : 0
  name                           = "${local.vm_display_name}-ha"
  location                       = var.location
  resource_group_name            = var.resource_group_name
  accelerated_networking_enabled = var.enable_accelerated_networking
  ip_forwarding_enabled          = true
  tags                           = merge(local.common_tags, { "nios-iface" = "ha" })

  # Primary IP config — always present.
  ip_configuration {
    name                          = "primary"
    subnet_id                     = var.data_subnet_id
    private_ip_address_allocation = "Dynamic"
    primary                       = true
  }

  # Floating VIP — only on the active peer (ha_vip_floats_here = true).
  # NIOS reassigns this to the surviving peer via the Azure API on failover.
  dynamic "ip_configuration" {
    for_each = var.ha_vip_floats_here ? [1] : []
    content {
      name                          = "vip"
      subnet_id                     = var.data_subnet_id
      private_ip_address_allocation = "Dynamic"
      primary                       = false
    }
  }
}

# ---- NSG associations (optional) ----

resource "azurerm_network_interface_security_group_association" "mgmt" {
  count                     = var.mgmt_nsg_id == "" ? 0 : 1
  network_interface_id      = azurerm_network_interface.mgmt.id
  network_security_group_id = var.mgmt_nsg_id
}

resource "azurerm_network_interface_security_group_association" "lan1" {
  count                     = var.lan1_nsg_id == "" ? 0 : 1
  network_interface_id      = azurerm_network_interface.lan1.id
  network_security_group_id = var.lan1_nsg_id
}

resource "azurerm_network_interface_security_group_association" "ha" {
  count                     = var.ha_enabled && var.ha_nsg_id != "" ? 1 : 0
  network_interface_id      = azurerm_network_interface.ha[0].id
  network_security_group_id = var.ha_nsg_id
}

# ---------------------------------------------------------------------------
# The VM.
# ---------------------------------------------------------------------------

resource "azurerm_linux_virtual_machine" "this" {
  name                = local.vm_display_name
  location            = var.location
  resource_group_name = var.resource_group_name
  size                = local.vm_size
  zone                = var.availability_zone == "" ? null : var.availability_zone
  availability_set_id = var.availability_set_id == "" ? null : var.availability_set_id

  admin_username                  = var.admin_username
  admin_password                  = var.admin_password
  disable_password_authentication = false

  network_interface_ids = concat(
    [
      azurerm_network_interface.mgmt.id,
      azurerm_network_interface.lan1.id,
    ],
    var.ha_enabled ? [azurerm_network_interface.ha[0].id] : [],
  )

  os_disk {
    name                 = "${local.vm_display_name}-osdisk"
    caching              = "ReadWrite"
    storage_account_type = var.disk_storage_account_type
    disk_size_gb         = local.disk_gb
  }

  dynamic "source_image_reference" {
    for_each = var.image_source == "marketplace" ? [1] : []
    content {
      publisher = var.marketplace_publisher
      offer     = var.marketplace_offer
      sku       = var.marketplace_sku
      version   = var.marketplace_version
    }
  }

  source_image_id = var.image_source == "custom_image" ? var.custom_image_id : null

  dynamic "plan" {
    for_each = var.image_source == "marketplace" ? [1] : []
    content {
      name      = var.marketplace_sku
      product   = var.marketplace_offer
      publisher = var.marketplace_publisher
    }
  }

  dynamic "identity" {
    for_each = length(var.user_assigned_identity_ids) > 0 ? [1] : []
    content {
      type         = "UserAssigned"
      identity_ids = var.user_assigned_identity_ids
    }
  }

  custom_data = base64encode(local.user_data_blob)

  tags = local.common_tags

  lifecycle {
    ignore_changes = [
      custom_data,
      source_image_reference,
      source_image_id,
    ]

    precondition {
      condition     = !(var.image_source == "custom_image" && var.custom_image_id == "")
      error_message = "image_source=custom_image requires a non-empty custom_image_id."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.model != "IB-V5005" && var.vm_size_override == "")
      error_message = "role=reporting without model=IB-V5005 is unusual. IB-V5005 is the dedicated Infoblox reporting appliance; pick it unless you know why. Set vm_size_override explicitly to suppress."
    }

    precondition {
      condition     = !(var.role == "reporting" && var.gridmaster_ip_addr == "")
      error_message = "role=reporting requires gridmaster_ip_addr. Reporting members NEVER run as a Grid Master."
    }

    precondition {
      condition = !(
        var.role == "captive_portal" &&
        length(setintersection(toset(var.services), toset(["dns", "dhcp", "rpz"]))) > 0
      )
      error_message = "role=captive_portal cannot co-host dns/dhcp/rpz services per Infoblox best practice."
    }

    precondition {
      condition = !(
        contains(["flex", "flex_msp"], var.licensing_mode) &&
        (contains(var.temp_licenses, "sw_tp") || contains(var.temp_licenses, "tp_sub"))
      )
      error_message = "IB-FLEX is incompatible with DNS Infrastructure Protection (sw_tp / tp_sub). See docs/dns-infrastructure-protection.md."
    }

    precondition {
      condition     = !(var.availability_zone != "" && var.availability_set_id != "")
      error_message = "availability_zone and availability_set_id are mutually exclusive — pick one."
    }

    precondition {
      condition     = !(var.ha_enabled && length(var.user_assigned_identity_ids) == 0)
      error_message = "ha_enabled = true requires user_assigned_identity_ids. Without a Managed Identity NIOS cannot call the Azure API to reassign the floating secondary IP on failover."
    }
  }
}

# ---------------------------------------------------------------------------
# Reporting data disk (separate managed disk on role = reporting).
# ---------------------------------------------------------------------------

resource "azurerm_managed_disk" "reporting_data" {
  count                = local.reporting_data_volume_gb > 0 ? 1 : 0
  name                 = "${local.vm_display_name}-reporting-data"
  location             = var.location
  resource_group_name  = var.resource_group_name
  zone                 = var.availability_zone == "" ? null : var.availability_zone
  storage_account_type = var.disk_storage_account_type
  create_option        = "Empty"
  disk_size_gb         = local.reporting_data_volume_gb
  tags                 = merge(local.common_tags, { "nios-iface" = "reporting-data" })
}

resource "azurerm_virtual_machine_data_disk_attachment" "reporting_data" {
  count              = local.reporting_data_volume_gb > 0 ? 1 : 0
  managed_disk_id    = azurerm_managed_disk.reporting_data[0].id
  virtual_machine_id = azurerm_linux_virtual_machine.this.id
  lun                = 0
  caching            = "None" # Reporting DB is write-heavy; no caching.
}

# ---------------------------------------------------------------------------
# Soft warnings.
# ---------------------------------------------------------------------------

check "ntp_servers_configured" {
  assert {
    condition     = length(var.ntp_servers) > 0 || var.confirm_ntp_out_of_band
    error_message = "Node ${var.name}: ntp_servers is empty and confirm_ntp_out_of_band is false. NIOS requires consistent NTP; drift breaks grid encryption."
  }
}

check "availability_placement_configured" {
  assert {
    condition     = var.availability_zone != "" || var.availability_set_id != ""
    error_message = "Node ${var.name}: neither availability_zone nor availability_set_id set. Azure regional outages will take the VM with them. Pin to an AZ (preferred) or an Availability Set."
  }
}

# ============================================================================
# Tests for modules/gcp/grid_node.
#
# Run:  terraform -chdir=modules/gcp/grid_node init && terraform test
#
# Pure-HCL: mock_provider "google" stands in for GCP, so no credentials and
# no resources. Covers machine-type selection, HA (three NICs, VIP alias,
# three-VPC and scope checks) and reporting (data disk, version gate).
# ============================================================================

mock_provider "google" {}

variables {
  name                  = "mem-dns-a"
  pop_name              = "usc1"
  role                  = "member"
  services              = ["dns"]
  model                 = "IB-V926"
  zone                  = "us-central1-a"
  image                 = "projects/my-project/global/images/nios-9-0-8"
  mgmt_subnet           = "projects/p/regions/us-central1/subnetworks/mgmt"
  data_subnet           = "projects/p/regions/us-central1/subnetworks/lan1"
  service_account_email = "nios@p.iam.gserviceaccount.com"
  admin_password        = "Correct-Horse-9-Battery!"
  grid_shared_secret    = "sharedsecret"
  gridmaster_ip_addr    = "10.20.0.10"
}

# --- Sizing -------------------------------------------------------------------

run "x6_on_908_uses_n4_hyperdisk_gvnic" {
  command = plan

  assert {
    condition     = google_compute_instance.this.machine_type == "n4-standard-8"
    error_message = "IB-V926 on 9.0.8 must map to n4-standard-8."
  }
  assert {
    condition     = google_compute_instance.this.boot_disk[0].initialize_params[0].type == "hyperdisk-balanced"
    error_message = "N4 needs a Hyperdisk boot disk."
  }
  assert {
    condition     = google_compute_instance.this.network_interface[0].nic_type == "GVNIC"
    error_message = "N4 needs gVNIC."
  }
  assert {
    condition     = google_compute_instance.this.boot_disk[0].initialize_params[0].size == 500
    error_message = "Default boot disk must be 500 GB."
  }
  assert {
    condition     = length(google_compute_instance.this.network_interface) == 2
    error_message = "Without HA there are exactly two NICs."
  }
}

run "x6_before_907_uses_n1" {
  command = plan

  variables {
    nios_version = "9.0.6"
  }

  assert {
    condition     = google_compute_instance.this.machine_type == "n1-highmem-8"
    error_message = "IB-V926 before 9.0.7 must map to n1-highmem-8."
  }
  assert {
    condition     = google_compute_instance.this.boot_disk[0].initialize_params[0].type == "pd-ssd"
    error_message = "N1 defaults to pd-ssd."
  }
}

run "x5_uses_n1" {
  command = plan

  variables {
    model = "IB-V1425"
  }

  assert {
    condition     = google_compute_instance.this.machine_type == "n1-highmem-4"
    error_message = "IB-V1425 must map to n1-highmem-4 (X5 has no N4 shape)."
  }
}

run "unknown_model_needs_override" {
  command = plan

  variables {
    model = "TE-V1425"
  }

  expect_failures = [google_compute_instance.this]
}

run "n4_override_with_pd_ssd_fails" {
  command = plan

  variables {
    disk_type = "pd-ssd"
  }

  expect_failures = [google_compute_instance.this]
}

# --- HA -----------------------------------------------------------------------

run "ha_node1_three_nics_and_vip" {
  command = plan

  variables {
    role                   = "gm"
    gridmaster_ip_addr     = ""
    ha_enabled             = true
    ha_vip_floats_here     = true
    ha_vip_address         = "10.30.0.10"
    ha_subnet              = "projects/p/regions/us-central1/subnetworks/ha"
    service_account_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  override_data {
    target = data.google_compute_subnetwork.mgmt[0]
    values = { network = "projects/p/global/networks/vpc-mgmt" }
  }
  override_data {
    target = data.google_compute_subnetwork.data[0]
    values = { network = "projects/p/global/networks/vpc-lan1" }
  }
  override_data {
    target = data.google_compute_subnetwork.ha[0]
    values = { network = "projects/p/global/networks/vpc-ha" }
  }

  assert {
    condition     = length(google_compute_instance.this.network_interface) == 3
    error_message = "HA adds nic2."
  }
  assert {
    condition     = google_compute_instance.this.network_interface[2].alias_ip_range[0].ip_cidr_range == "10.30.0.10/32"
    error_message = "Node 1 carries the VIP as a /32 alias IP."
  }
  assert {
    condition     = output.vip_private_ip == "10.30.0.10"
    error_message = "vip_private_ip must be the bare VIP."
  }
}

run "ha_node2_has_no_alias" {
  command = plan

  variables {
    role                   = "gm"
    gridmaster_ip_addr     = ""
    ha_enabled             = true
    ha_subnet              = "projects/p/regions/us-central1/subnetworks/ha"
    service_account_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  override_data {
    target = data.google_compute_subnetwork.mgmt[0]
    values = { network = "projects/p/global/networks/vpc-mgmt" }
  }
  override_data {
    target = data.google_compute_subnetwork.data[0]
    values = { network = "projects/p/global/networks/vpc-lan1" }
  }
  override_data {
    target = data.google_compute_subnetwork.ha[0]
    values = { network = "projects/p/global/networks/vpc-ha" }
  }

  assert {
    condition     = length(google_compute_instance.this.network_interface[2].alias_ip_range) == 0
    error_message = "Node 2 must not carry the VIP alias."
  }
  assert {
    condition     = output.vip_private_ip == ""
    error_message = "Node 2 has no VIP output."
  }
}

run "ha_shared_vpc_fails" {
  command = plan

  variables {
    ha_enabled             = true
    ha_subnet              = "projects/p/regions/us-central1/subnetworks/ha"
    service_account_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  override_data {
    target = data.google_compute_subnetwork.mgmt[0]
    values = { network = "projects/p/global/networks/vpc-a" }
  }
  override_data {
    target = data.google_compute_subnetwork.data[0]
    values = { network = "projects/p/global/networks/vpc-b" }
  }
  override_data {
    target = data.google_compute_subnetwork.ha[0]
    values = { network = "projects/p/global/networks/vpc-b" }
  }

  expect_failures = [google_compute_instance.this]
}

run "ha_without_cloud_platform_scope_fails" {
  command = plan

  variables {
    ha_enabled = true
    ha_subnet  = "projects/p/regions/us-central1/subnetworks/ha"
  }

  override_data {
    target = data.google_compute_subnetwork.mgmt[0]
    values = { network = "projects/p/global/networks/vpc-mgmt" }
  }
  override_data {
    target = data.google_compute_subnetwork.data[0]
    values = { network = "projects/p/global/networks/vpc-lan1" }
  }
  override_data {
    target = data.google_compute_subnetwork.ha[0]
    values = { network = "projects/p/global/networks/vpc-ha" }
  }

  expect_failures = [google_compute_instance.this]
}

run "ha_without_subnet_rejected" {
  command = plan

  variables {
    ha_enabled = true
  }

  expect_failures = [var.ha_subnet]
}

run "ha_before_904_fails" {
  command = plan

  variables {
    nios_version           = "9.0.3"
    ha_enabled             = true
    ha_subnet              = "projects/p/regions/us-central1/subnetworks/ha"
    service_account_scopes = ["https://www.googleapis.com/auth/cloud-platform"]
  }

  override_data {
    target = data.google_compute_subnetwork.mgmt[0]
    values = { network = "projects/p/global/networks/vpc-mgmt" }
  }
  override_data {
    target = data.google_compute_subnetwork.data[0]
    values = { network = "projects/p/global/networks/vpc-lan1" }
  }
  override_data {
    target = data.google_compute_subnetwork.ha[0]
    values = { network = "projects/p/global/networks/vpc-ha" }
  }

  expect_failures = [google_compute_instance.this]
}

# --- Reporting ------------------------------------------------------------------

run "reporting_on_920_gets_data_disk" {
  command = plan

  variables {
    role         = "reporting"
    services     = []
    model        = "IB-V5005"
    nios_version = "9.2.0"
  }

  assert {
    condition     = google_compute_disk.reporting[0].size == 1000
    error_message = "IB-V5005 defaults to a 1000 GB reporting disk."
  }
  assert {
    condition     = google_compute_disk.reporting[0].type == "hyperdisk-balanced"
    error_message = "Reporting disk follows the N4 disk type."
  }
  assert {
    condition     = google_compute_instance.this.machine_type == "n4-highmem-16"
    error_message = "IB-V5005 maps to n4-highmem-16."
  }
  assert {
    condition     = strcontains(nonsensitive(google_compute_instance.this.metadata["user-data"]), "nios IB-V5005 reporting")
    error_message = "Reporting nodes get the reporting temp license."
  }
}

run "reporting_before_920_fails" {
  command = plan

  variables {
    role     = "reporting"
    services = []
    model    = "IB-V5005"
  }

  expect_failures = [google_compute_instance.this]
}

run "reporting_disk_below_250_rejected" {
  command = plan

  variables {
    role                     = "reporting"
    model                    = "IB-V5005"
    nios_version             = "9.2.0"
    reporting_data_volume_gb = 100
  }

  expect_failures = [var.reporting_data_volume_gb]
}

run "non_reporting_has_no_data_disk" {
  command = plan

  assert {
    condition     = length(google_compute_disk.reporting) == 0
    error_message = "Only reporting nodes get a data disk."
  }
}

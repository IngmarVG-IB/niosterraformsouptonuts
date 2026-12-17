output "stage" {
  description = "The stage this state was last applied with: \"gm\" or \"members\"."
  value       = var.stage
}

output "gm_ip" {
  description = "LAN1 address of the lab Grid Master: where the backup is restored and where Tourniquet connects."
  value       = module.grid.gm_contact_ip
}

output "node_ips" {
  description = "Map of lab node name to LAN1 address, for the nodes built so far."
  value       = module.grid.node_ips
}

output "lab_plan" {
  description = "What scripts/lab-restore-backup.sh needs to know about the lab: the Grid Master, and for every member in the template its host name in the backup and its lab address. Read it with `terraform output -json lab_plan`."
  value = {
    # The template this plan was computed from: the restore script refuses a
    # plan that is older than the template file.
    template_path        = abspath(var.grid_template_path)
    template_sha256      = filesha256(var.grid_template_path)
    source_grid_name     = try(local.raw.grid.name, "")
    nios_version         = try(local.raw.grid.nios_version, "")
    tourniquet_grid_name = var.tourniquet_grid_name
    gm                   = try(local.gms[0], null)
    members              = [for m in local.members : m if m.role != "gm"]
  }
}

output "_admin_password" {
  description = "Admin password of the lab nodes as they boot. On the Grid Master it stops working at the restore, which brings production's admin accounts."
  value       = module.grid._admin_password
  sensitive   = true
}

output "_grid_shared_secret" {
  description = "Shared secret the lab members join with. scripts/lab-restore-backup.sh sets it on the restored grid."
  value       = module.grid._grid_shared_secret
  sensitive   = true
}

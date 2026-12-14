terraform {
  required_version = ">= 1.6.0"

  required_providers {
    libvirt = {
      source = "dmacvicar/libvirt"
      # Ceiling < 0.9.0: this module targets the 0.7.x/0.8.x libvirt_volume
      # schema (base_volume_id / size / format). v0.9.x renamed those to
      # backing_store / capacity — a BREAKING change shipped in a 0.x MINOR
      # (SemVer 0.x doesn't protect minors). See docs/dependency-security.md.
      version = ">= 0.7.6, < 0.9.0"
    }
  }
}

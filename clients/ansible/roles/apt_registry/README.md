# apt_registry

Installs the internal APT repository source and signing key using the modern `deb822` format.

## Example playbook

```yaml
- hosts: noble_hosts
  become: true
  roles:
    - role: apt_registry
      vars:
        apt_registry_name: yourorg
        apt_registry_url: https://apt.internal.example.com/
        apt_registry_key_url: https://apt.internal.example.com/keys/apt-repo.gpg
```
"""Select local OS hosts with Ansible's native --limit semantics, including @files."""
from ansible.errors import AnsibleError
from ansible.inventory.manager import InventoryManager
from ansible.plugins.lookup import LookupBase


class LookupModule(LookupBase):
    def run(self, terms, variables=None, **kwargs):
        # Like inventory_hostnames, reconstruct the inventory exposed to lookups.
        # Unlike that lookup, use subset() for --limit: get_hosts(pattern=limit)
        # treats @retry-file as a literal hostname rather than expanding its lines.
        manager = InventoryManager(self._loader, parse=False)
        for group, hosts in variables['groups'].items():
            manager.add_group(group)
            for host in hosts:
                manager.add_host(host, group=group)
        manager.subset(kwargs.get('limit'))
        hosts = [host.name for host in manager.get_hosts(pattern=terms)]
        if not hosts:
            raise AnsibleError('The host limit selects no dotfiles host for this operating system')
        return hosts

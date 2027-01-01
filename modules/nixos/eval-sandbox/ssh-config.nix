# `Host eval-*` for the system-wide ssh_config, on pegasus and serenity alike.
# Names follow the task, not the slot, and both helpers run on pegasus, so a
# task keeps one name and one host key wherever it is opened from. The trailing
# `Host *` stops this block capturing whatever ssh_config lines follow it.
{ proxyCommand, knownHostsCommand }:

''
  Host eval-*
    User dev
    ProxyCommand ${proxyCommand}
    KnownHostsCommand ${knownHostsCommand}
    UserKnownHostsFile /dev/null
    StrictHostKeyChecking yes
    ForwardAgent no
    ForwardX11 no
    PermitLocalCommand no
    ServerAliveInterval 15
  Host *
''

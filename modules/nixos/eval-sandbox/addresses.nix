# Addressing for the eval sandbox, shared by the host, the guest and evalbox.
# Host-only /32s: nothing here is routed anywhere.
{ lib, count }:

rec {
  service = "10.213.0.1";
  slotPrefix = "10.213.0.1"; # + slot index → 10.213.0.11, .12, …
  egressPort = 3128;
  llmPort = 8080;

  slots = map
    (index: {
      inherit index;
      tap = "evalbox${toString index}";
      ip = "${slotPrefix}${toString index}";
      mac = "02:ea:b0:00:00:0${toString index}";
    })
    (lib.genList (i: i + 1) count);
}

#!/bin/sh
# Toybox printf di Android menulis per potongan: node kernel menolak (EINVAL) atau nilainya terpotong.
# Tulisan ke sysfs/procfs wajib lewat echo. Tes ini menolak printf yang diarahkan ke node kernel.
cd "$(dirname "$0")/../.." || exit 1
# tujuan yang berupa node kernel: path /sys /proc langsung, atau variabel yang menampung node
NODE='(/sys/|/proc/|\$1"|\$CH_NODE"|\$_z/mode"|\$_node"|\$_p"|\$_ged"|\$_kb/|\$_gcpp/|\$_ggp/|\$_ggd/|\$g/min_freq)'
bad=$(grep -rnE "(printf[^|;]*[^0-9&]|stop_norm |stop_val )> *\"?$NODE" module app/src/main/java --include=*.sh --include=*.kt \
    | grep -v 'module/common/\(autoctl\|gamescan\|monitor\)\.sh.*\$1"')
if [ -n "$bad" ]; then echo "$bad"; echo "GAGAL: printf menulis ke node kernel"; exit 1; fi
echo "OK: tidak ada printf yang menulis ke node kernel"

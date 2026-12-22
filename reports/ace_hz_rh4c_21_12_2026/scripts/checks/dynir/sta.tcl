# Common loader: F = final/ views, LIBC = liberty corner suffix, RC = min|max SPEF.
set F $::env(F); set c $::env(LIBC); set rc $::env(RC); set TOP grouper_soc_chip_core
read_db $F/odb/$TOP.odb
read_liberty $::env(SC)__$c.lib
read_liberty $::env(SRAM)__$c.lib
read_sdc $F/sdc/$TOP.sdc
read_spef $F/spef/$rc/$TOP.$rc.spef

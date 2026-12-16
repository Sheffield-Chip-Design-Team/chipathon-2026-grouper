# Global-route setup matching the flow's OpenROAD.GlobalRouting step for
# config_ace_hz.yaml: RT_MIN/MAX_LAYER Metal2-Metal5, GRT_ADJUSTMENT 0.3, then
# GRT_LAYER_ADJUSTMENTS "0.0 ..." per routing layer (which overrides the 0.3),
# GRT_MACRO_EXTENSION 0. Override with ECO_RT_MIN/ECO_RT_MAX.
set _rt_min [expr {[info exists ::env(ECO_RT_MIN)] ? $::env(ECO_RT_MIN) : "Metal2"}]
set _rt_max [expr {[info exists ::env(ECO_RT_MAX)] ? $::env(ECO_RT_MAX) : "Metal5"}]
set_routing_layers -signal $_rt_min-$_rt_max -clock $_rt_min-$_rt_max
set_global_routing_layer_adjustment * 0.3
foreach layer [[ord::get_db_tech] getLayers] {
    if { [$layer getRoutingLevel] >= 1 } {
        set_global_routing_layer_adjustment [$layer getName] 0.0
    }
}
set_macro_extension 0

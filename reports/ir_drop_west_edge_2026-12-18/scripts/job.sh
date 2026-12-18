#!/bin/bash
export PDK_ROOT=/foss/pdks PDK=gf180mcuD
openroad -exit /foss/shared/grouper_ir_active/ir_active.tcl 2>&1 | tee /foss/runs/ir_active.log

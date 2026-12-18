#!/bin/bash
export PDK_ROOT=/foss/pdks PDK=gf180mcuD
openroad -exit /foss/shared/grouper_ir_active/west2.tcl 2>&1 | tee /foss/runs/west2.log

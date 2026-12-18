#!/bin/bash
openroad -exit /foss/shared/grouper_ir_active/ring.tcl 2>&1 | tee /foss/runs/ring.log

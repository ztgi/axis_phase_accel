if {[info exists ::env(AXIS_REGRESSION_WAVES)] && $::env(AXIS_REGRESSION_WAVES) eq "1"} {
    log_wave -r /tb_axis_phase_datapath_regression/*
}
run all
quit

# Recreate a source-based Vivado project without committing local .xpr files.
# Usage: vivado -mode batch -source scripts/create_project.tcl
# Optional arguments: -tclargs <output_directory> <part>

set repo_dir [file normalize [file join [file dirname [info script]] ..]]
set project_dir [file join $repo_dir bulid github_project]
set part_name xc7z100ffv900-2

if {[llength $argv] > 0} {
    set project_dir [file normalize [lindex $argv 0]]
}
if {[llength $argv] > 1} {
    set part_name [lindex $argv 1]
}
if {[llength $argv] > 2} {
    error "Usage: create_project.tcl ?output_directory? ?part?"
}

# Enumerate HDL sources recursively; directories are sorted for consistency.
proc collect_hdl_files {directory} {
    set sources {}
    foreach entry [lsort [glob -nocomplain -directory $directory *]] {
        if {[file isdirectory $entry]} {
            set sources [concat $sources [collect_hdl_files $entry]]
        } elseif {[string tolower [file extension $entry]] in {.sv .v .vhd .vhdl}} {
            lappend sources $entry
        }
    }
    return $sources
}

set rtl_sources [collect_hdl_files [file join $repo_dir rtl]]
set tb_sources [collect_hdl_files [file join $repo_dir tb]]
set constraint_sources [glob -nocomplain -directory [file join $repo_dir constraints] *.xdc]

if {[llength $rtl_sources] == 0} {
    error "No RTL sources found under $repo_dir/rtl"
}

# Do not force an overwrite of an existing local project.
create_project axis_phase_accel $project_dir -part $part_name
set_property target_language Verilog [current_project]
set_property simulator_language Mixed [current_project]
set_property target_simulator XSim [current_project]

add_files -fileset sources_1 -norecurse $rtl_sources
if {[llength $tb_sources] > 0} {
    add_files -fileset sim_1 -norecurse $tb_sources
}
if {[llength $constraint_sources] > 0} {
    add_files -fileset constrs_1 -norecurse $constraint_sources
}

# Use the existing datapath and self-checking integration regression tops.
set_property top axis_phase_datapath [get_filesets sources_1]
set_property top tb_axis_phase_datapath_regression [get_filesets sim_1]
update_compile_order -fileset sources_1
update_compile_order -fileset sim_1

puts "Created project: [file join $project_dir axis_phase_accel.xpr]"

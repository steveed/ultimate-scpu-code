project_open ultimate-scpu128
create_timing_netlist
read_sdc
update_timing_netlist
report_timing -setup -npaths 2 -detail full_path -file worst_path.rpt
delete_timing_netlist
project_close

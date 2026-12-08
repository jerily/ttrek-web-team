package ifneeded ttrek-web-team 0.2.1 [list source [file join $dir team.tcl]]
package ifneeded ttrek-web-team::manifest 0.2.1 [list apply {{dir} {
    package require ttrek-web-core 0.2.16
    ::ttrek::web::core::register ttrek-web-team $dir
    package provide ttrek-web-team::manifest 0.2.1
}} $dir]
package ifneeded ttrek-web-team::handler 1.2 [list source [file join $dir invitation.tcl]]

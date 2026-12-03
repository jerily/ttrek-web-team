namespace eval ::ttrek::web::team {
    variable root [file dirname [file normalize [info script]]]
}
package require ttrek-web-team::manifest 0.1.4

# Keep operation schemas and access rules alongside the planned method and path.
proc ::ttrek::web::team::handler_mount {package prefix} {
    set manifest [::ttrek::web::core::manifest $package]
    set plan [::ttrek::web::core::route_plan $manifest $prefix {}]
    set routes {}
    foreach declaration [dict get $manifest routes] {
        dict set declarations [dict get $declaration id] $declaration
    }
    foreach route [dict get $plan routes] {
        lappend routes [dict merge [dict get $declarations [dict get $route id]] $route]
    }
    return [dict create root [::ttrek::web::core::directory $package] routes $routes]
}

# Supply safe routes and their installation directory to the application's dispatcher.
proc ::ttrek::web::team::mount {args} {
    set options [::ttrek::web::core::options {-prefix /} {*}$args]
    return [::ttrek::web::team::handler_mount ttrek-web-team [dict get $options -prefix]]
}

package provide ttrek-web-team 0.1.4

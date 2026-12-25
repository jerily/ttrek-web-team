namespace eval ::ttrek::web::team {
    variable root [file dirname [file normalize [info script]]]
}
package require -exact ttrek-web-team::manifest 0.3.5
source [file join $::ttrek::web::team::root groups.tcl]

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
    set root [::ttrek::web::core::directory $package]
    set stylesheets {}
    foreach file [glob -nocomplain -types f -directory [file join $root assets] *.css] {
        set path "[string trimright $prefix /]/_assets/[file tail $file]"
        dict set stylesheets $path [list ::ttrek::web::team::stylesheet $file]
    }
    return [dict create root $root routes $routes stylesheets $stylesheets]
}

# The mount binds a package file to each exact URL when it plans the routes.
proc ::ttrek::web::team::stylesheet {file request context params} {
    set body {}
    if {[dict get $request method] eq "GET"} {set body [::ttrek::web::core::read_text $file]}
    return [::ttrek::web::core::response 200 $body text/css]
}

# Supply safe routes and their installation directory to the application's dispatcher.
proc ::ttrek::web::team::mount {args} {
    set options [::ttrek::web::core::options {-prefix /} {*}$args]
    return [::ttrek::web::team::handler_mount ttrek-web-team [dict get $options -prefix]]
}

# Render the authorized app route in the admin console's detail view.
proc ::ttrek::web::team::workspace_groups_widget {dispatch properties request context} {
    dict set request method GET
    set response [{*}$dispatch workspace_groups_widget $request $context]
    set status [dict get $response statusCode]
    if {$status != 200} {throw [list WEB CORE $status] [dict get $response body]}
    return [dict create content [list S [dict get $response body]]]
}

package provide ttrek-web-team 0.3.5

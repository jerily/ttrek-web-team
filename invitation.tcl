package require twebserver
package require thashlib
namespace eval ::ttrek::web::team {}

# The host supplies the configured origin and the authenticated account record.
proc ::ttrek::web::team::invite_context {origin user} {
    set email {}
    if {[dict getdef $user email_verified 0]} {set email [string tolower [string trim [dict get $user email]]]}
    return [dict create origin $origin email $email]
}

proc ::ttrek::web::team::invitation {prefix member services operation args} {
    if {$member eq {} || ![dict exists $services default]} {error "Sign in to use an invitation."}
    set context [{*}[dict get $services default]]
    set address [dict get $context email]
    switch -- $operation {
        context {
            if {[llength $args]} {error "Expected invitation context"}
            return [dict create verified [expr {$address ne {}}] url "[string trimright [dict get $context origin] /][string trimright $prefix /]/invite"]
        }
        issue {
            if {[llength $args] != 1} {error "Expected invitation issue email"}
            set recipient [string tolower [string trim [lindex $args 0]]]
            set hex [string toupper [binary encode hex [::twebserver::random_bytes 6]]]
            return [dict create code [join [regexp -all -inline {.{4}} $hex] -] digest [::thashlib::sha256 -hex [list $recipient $hex]]]
        }
        digest {
            set code [string toupper [string map [list - {} { } {}] [lindex $args 0]]]
            if {$address eq {} || [llength $args] != 1 || ![regexp {^[0-9A-F]{12}$} $code]} {return {}}
            return [::thashlib::sha256 -hex [list $address $code]]
        }
        default {error "Unknown invitation operation"}
    }
}

proc ::ttrek::web::team::invitation_sample {prefix writable} {
    return [dict create origin https://example.invalid email member@example.invalid]
}
package provide ttrek-web-team::handler 1.0

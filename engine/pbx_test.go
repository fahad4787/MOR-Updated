package main

import "testing"

func TestExtlineApp(t *testing.T) {
	cases := []struct{ app, data, want string }{
		{"Dial", "SIP/dev1,60,il", "Dial(PJSIP/dev1,60,i)"},
		{"Dial", "Local/101@mor_local/n&Local/102@mor_local/n,60,", "Dial(Local/101@mor_local/n&Local/102@mor_local/n,60,)"},
		{"Dial", "SIP/a&SIP/b,30", "Dial(PJSIP/a&PJSIP/b,30)"},
		{"AGI", "/var/lib/asterisk/agi-bin/mor_local_cdr, 164", "AGI(${ENGINE}/localcdr,164)"},
		{"AGI", "mor_feature_codes,${CDR(ACCOUNTCODE)},52", "AGI(${ENGINE}/featurecode,${CHANNEL(accountcode)},52)"},
		{"AGI", "/var/lib/asterisk/agi-bin/mor_ivr", "NoOp(old helper mor_ivr is not used on this server)"},
		{"Set", "CDR(ACCOUNTCODE)=34", "Set(CHANNEL(accountcode)=34)"},
		{"Goto", "mor|123|1", "Goto(mor,123,1)"},
		{"GotoIf", `$[$["${DIALSTATUS}" = "CHANUNAVAIL"]|$["${DIALSTATUS}" = "CONGESTION"]]?301`, `GotoIf($[$["${DIALSTATUS}" = "CHANUNAVAIL"]|$["${DIALSTATUS}" = "CONGESTION"]]?301)`},
		{"NoOp", "a;b", `NoOp(a\;b)`},
	}
	for _, c := range cases {
		got, ok := extlineApp(c.app, c.data)
		if !ok || got != c.want {
			t.Errorf("%s(%s) = %q %v, want %q", c.app, c.data, got, ok, c.want)
		}
	}
	if _, ok := extlineApp("mor", "123"); ok {
		t.Error("app mor should be skipped")
	}
	if _, ok := extlineApp("Bad App", ""); ok {
		t.Error("bad app name should be skipped")
	}
}

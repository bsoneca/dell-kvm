package spectron

flow: #Flow & {
	name:  "kvm"
	rules: "v1"
	ir: sha256: "7386dca777a79e7e863f6e308d64675ce9203404260349531cd2d340cbe70f75"
	for m, events in {session: ["pair", "packet", "disconnect"], display: ["hdmi", "tb", "split", "toggle", "cross"]} {
		machines: (m): {
			key:       "id"
			spawnedBy: "outside"
			chart: setup: {
				version: 1
				types: {
					context: {type: "object", fields: {id: #Int}}
					input:   {type: "object", fields: {}}
					view:    context
					for e in events {
						events: (e): {tier: "omnishell", payload: {type: "object", fields: {}}}
					}
				}
			}
		}
	}
	machines: session: {
		startIn: ["waiting"]
		chart: config: {
			initial: "waiting"
			states: {
				waiting: {on: {pair: [{target: "active"}], disconnect: [{target: "closed"}]}, meta: ignore: ["packet"]}
				active:  {on: {packet: [{target: "active"}], disconnect: [{target: "closed"}]}, meta: ignore: ["pair"]}
				closed: meta: ignore: ["pair", "packet", "disconnect"]
			}
		}
	}
	properties: single_session: {
		stays: {machine: "session", states: ["closed"]}
		note:  "A disconnected session cannot resume. Pair again with a new session."
	}
	machines: display: {
		startIn: ["hdmi"]
		chart: config: {
			initial: "hdmi"
			states: {
				for s, splitState in {hdmi: "split_hdmi", tb: "split_tb", split_hdmi: "split_hdmi", split_tb: "split_tb"} {
					(s): on: {hdmi: [{target: "hdmi"}], tb: [{target: "tb"}], split: [{target: splitState}]}
				}
				hdmi: on:       {toggle: [{target: "split_hdmi"}], cross: [{target: "tb"}]}
				tb: on:         {toggle: [{target: "split_tb"}], cross: [{target: "hdmi"}]}
				split_hdmi: on: {toggle: [{target: "hdmi"}], cross: [{target: "split_hdmi"}]}
				split_tb: on:   {toggle: [{target: "tb"}], cross: [{target: "split_tb"}]}
			}
		}
	}
	bounds: {instances: 2, contacts: [], clock: [0], values: {}}
}
lowered: #Program & (#Lower & {"flow": flow}).out

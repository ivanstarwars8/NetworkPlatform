package engine

import (
	"context"
	"net"
	"strings"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/features/outbound"
	"github.com/xtls/xray-core/features/routing"
	"github.com/xtls/xray-core/transport/internet/tagged"
)

func (r *run) raceContext() context.Context { return instanceContext(r.instance) }

func (r *run) raceDialer(req raceRequest) (raceDial, bool) {
	dispatcher, ok := r.instance.GetFeature(routing.DispatcherType()).(routing.Dispatcher)
	if !ok || tagged.Dialer == nil {
		return nil, false
	}
	manager, ok := r.instance.GetFeature(outbound.ManagerType()).(outbound.Manager)
	if !ok {
		return nil, false
	}
	selector, ok := manager.(outbound.HandlerSelector)
	if !ok {
		return nil, false
	}
	// Prefix expansion must match the balancer, not arbitrary supplied handler names.
	members := make(map[string]bool)
	for _, spec := range balancers(r.config) {
		if spec.Tag == req.Group {
			for _, tag := range selector.Select(spec.Selector) {
				members[tag] = true
			}
			break
		}
	}
	for _, handler := range r.prep.summary.Outbounds {
		if strings.Contains(handler.Type, ".freedom.") || strings.Contains(handler.Type, ".blackhole.") ||
			strings.Contains(handler.Type, ".dns.") || strings.Contains(handler.Type, ".loopback.") {
			delete(members, handler.Tag)
		}
	}
	for _, member := range req.Members {
		if !members[member.Tag] || manager.GetHandler(member.Tag) == nil {
			return nil, false
		}
	}
	// Same forced outbound path as the core observatory. Never use core.Dial
	// or an ordinary net.Dialer: they would not guarantee the chosen leaf.
	return func(ctx context.Context, tag, address string) (net.Conn, error) {
		dest, err := xnet.ParseDestination("tcp:" + address)
		if err != nil {
			return nil, err
		}
		return tagged.Dialer(ctx, dispatcher, dest, tag)
	}, true
}

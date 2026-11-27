//===----------------------------------------------------------------------===//
//
// This source file is part of the Swift.org open source project
//
// Copyright (c) 2018 Apple Inc. and the Swift project authors
// Licensed under Apache License v2.0 with Runtime Library Exception
//
// See https://swift.org/LICENSE.txt for license information
// See https://swift.org/CONTRIBUTORS.txt for the list of Swift project authors
//
//===----------------------------------------------------------------------===//

// Modified for Mine: selected path/interface/monitor APIs use a real Linux/GCD
// backend. Endpoint/connection APIs are outside this source subset.
import Foundation
import Dispatch
import _MineNetworkShims

public struct NWInterface: Hashable, CustomDebugStringConvertible {
    public enum InterfaceType: Equatable { case other, wifi, cellular, wiredEthernet, loopback }
    public let type: InterfaceType
    public let name: String
    public let index: Int
    public var debugDescription: String { name }
    public static func ==(lhs: NWInterface,rhs: NWInterface)->Bool {lhs.index==rhs.index && lhs.name==rhs.name}
    public func hash(into h:inout Hasher){h.combine(index);h.combine(name)}
    fileprivate init(_ raw:mine_network_interface) {
        var v=raw;index=Int(raw.index)
        name=withUnsafePointer(to:&v.name){p in p.withMemoryRebound(to:CChar.self,capacity:16){String(cString:$0)}}
        switch raw.type {case 1:type = .wifi;case 2:type = .cellular;case 3:type = .wiredEthernet;case 4:type = .loopback;default:type = .other}
    }
}
public struct NWPath: Equatable, CustomDebugStringConvertible {
    public enum Status: Equatable {case satisfied, unsatisfied, requiresConnection}
    public let status: Status
    public let availableInterfaces: [NWInterface]
    public let supportsIPv4: Bool
    public let supportsIPv6: Bool
    public let supportsDNS: Bool
    private let usedTypes: UInt32
    public var debugDescription:String {"Mine path(status: \(status), interfaces: \(availableInterfaces))"}
    public func usesInterfaceType(_ type:NWInterface.InterfaceType)->Bool {
        let value:UInt32
        switch type {case .other:value=0;case .wifi:value=1;case .cellular:value=2;case .wiredEthernet:value=3;case .loopback:value=4}
        return usedTypes & (1<<value) != 0
    }
    fileprivate init(_ p:mine_network_path?=nil,_ list:UnsafePointer<mine_network_interface>?=nil) {
        status=p?.satisfied==1 ? .satisfied:.unsatisfied;usedTypes=p?.used_types ?? 0
        let flags=p?.capabilities ?? 0
        supportsIPv4=flags&1 != 0;supportsIPv6=flags&2 != 0;supportsDNS=flags&4 != 0
        var items:[NWInterface]=[]
        if let p=p, let list=list,p.count<=4096 {for i in 0..<Int(p.count){items.append(NWInterface(list[i]))}}
        availableInterfaces=items
    }
}
@_objcRuntimeName(_TtC7Network14_NWPathMonitor)
public final class NWPathMonitor {
    private let lock=NSLock()
    private var path=NWPath()
    private var handler:((NWPath)->Void)?
    private var selectedQueue:DispatchQueue?
    private var started=false,cancelled=false
    private let state:UnsafeMutableRawPointer
    public var currentPath:NWPath {lock.lock();defer{lock.unlock()};return path}
    public var pathUpdateHandler:((NWPath)->Void)? {
        get{lock.lock();defer{lock.unlock()};return handler}
        set{lock.lock();let old=handler;handler=newValue;lock.unlock();withExtendedLifetime(old){}}
    }
    public var queue:DispatchQueue?{lock.lock();defer{lock.unlock()};return selectedQueue}
    public init(){guard let raw=mine_network_monitor_create()else{preconditionFailure("network monitor allocation failed")};state=raw}
    public func start(queue:DispatchQueue) {
        lock.lock();if started || cancelled{lock.unlock();return};started=true;selectedQueue=queue;lock.unlock()
        let result=mine_network_monitor_start(state,queue){[weak self] header,interfaces in
            guard let self=self,let header=header else{return}
            let next=NWPath(header.pointee,interfaces)
            self.lock.lock();if self.cancelled{self.lock.unlock();return}
            self.path=next;let callback=self.handler;self.lock.unlock();callback?(next)
        }
        if result != 0 {lock.lock();selectedQueue=nil;lock.unlock()}
    }
    public func cancel(){lock.lock();cancelled=true;lock.unlock();mine_network_monitor_cancel(state)}
    deinit{mine_network_monitor_release(state)}
}

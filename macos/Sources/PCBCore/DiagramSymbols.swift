/// The symbols of Novrin Schematic 0.1 with their pins: id, title, role, and for each pin its id, printed number, tip and root.
/// Roles: p is a part, d a device other contacts can belong to, c a contact of a device, s a supply, which is only a name.
enum DiagramSymbols {
    static let table = """
    amplifier|Operational amplifier|p|-,2,-3,-1,-2,-1 +,3,-3,1,-2,1 O,6,3,0,2,0
    arrester|Surge arrester|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    breaker|Circuit breaker|d|1,1,0,-2,0,-1 2,2,0,2,0,1
    breaker.3|Circuit breaker, 3 poles|d|1,1,-4,-2,-4,-1 2,2,-4,2,-4,1 3,3,0,-2,0,-1 4,4,0,2,0,1 5,5,4,-2,4,-1 6,6,4,2,4,1
    breaker.residual|Residual current breaker|d|1,1,-2,-3,-2,-2 2,2,-2,3,-2,2 3,N,2,-3,2,-2 4,N,2,3,2,2
    button.break|Push button, breaks|d|1,11,0,-2,0,-1 2,12,0,2,0,1
    button.emergency|Emergency stop|d|1,11,0,-2,0,-1 2,12,0,2,0,1
    button.make|Push button, makes|d|1,13,0,-2,0,-1 2,14,0,2,0,1
    buzzer|Buzzer|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    capacitor|Capacitor|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    capacitor.polarised|Capacitor with plus side|p|+,+,0,-2,0,-1 -,−,0,2,0,1
    contact.break|Contact, breaks|c|1,11,0,-2,0,-1 2,12,0,2,0,1
    contact.changeover|Contact, changes over|c|1,11,0,2,0,1 2,12,-1,-2,-1,-1 4,14,1,-2,1,-1
    contact.make|Contact, makes|c|1,13,0,-2,0,-1 2,14,0,2,0,1
    contact.power3|Main contacts, 3 poles|c|1,1,-4,-2,-4,-1 2,2,-4,2,-4,1 3,3,0,-2,0,-1 4,4,0,2,0,1 5,5,4,-2,4,-1 6,6,4,2,4,1
    diode|Diode|p|A,A,0,-2,0,-1 K,K,0,2,0,1
    diode.zener|Zener diode|p|A,A,0,-2,0,-1 K,K,0,2,0,1
    fuse|Fuse|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    heater|Heater|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    inductor|Coil|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    lamp|Lamp|p|1,X1,0,-2,0,-1 2,X2,0,2,0,1
    led|Light diode (LED)|p|A,A,0,-2,0,-1 K,K,0,2,0,1
    meter.ampere|Ammeter|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    meter.volt|Voltmeter|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    mosfet.n|MOSFET, N channel|p|G,G,-2,1,-1,1 D,D,1,-2,1,-1 S,S,1,2,1,1
    mosfet.p|MOSFET, P channel|p|G,G,-2,-1,-1,-1 D,D,1,2,1,1 S,S,1,-2,1,-1
    motor.1|Motor, single phase|p|1,U,0,-3,0,-2 2,N,0,3,0,2 PE,PE,4,0,2,0
    motor.3|Motor, three phase|p|U,U,-2,-3,-2,-1 V,V,0,-3,0,-2 W,W,2,-3,2,-1 PE,PE,4,0,2,0
    motor.dc|Motor, DC|p|1,+,0,-2,0,-1 2,−,0,2,0,1
    optocoupler|Optocoupler|p|1,1,-3,-1,-2,-1 2,2,-3,1,-2,1 4,4,3,-1,2,-1 3,3,3,1,2,1
    overload|Overload relay|d|1,1,-4,-2,-4,-1 2,2,-4,2,-4,1 3,3,0,-2,0,-1 4,4,0,2,0,1 5,5,4,-2,4,-1 6,6,4,2,4,1
    plug|Plug pin|p|1,1,0,2,0,1
    potentiometer|Potentiometer|p|1,1,0,-2,0,-1 2,2,0,2,0,1 3,3,2,0,1,0
    rectifier|Bridge rectifier|p|1,~,0,-3,0,-2 2,~,0,3,0,2 +,+,3,0,2,0 -,−,-3,0,-2,0
    relay.coil|Relay coil|d|A1,A1,0,-2,0,-1 A2,A2,0,2,0,1
    relay.off-delay|Timer coil, delays off|d|A1,A1,0,-2,0,-1 A2,A2,0,2,0,1
    relay.on-delay|Timer coil, delays on|d|A1,A1,0,-2,0,-1 A2,A2,0,2,0,1
    resistor|Resistor|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    resistor.ntc|Temperature resistor|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    resistor.variable|Variable resistor|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    socket|Socket contact|p|1,1,0,2,0,1
    socket.mains|Socket outlet|p|L,L,-2,2,-2,1 N,N,0,2,0,1 PE,PE,2,2,2,1
    source.ac|Voltage source, AC|p|1,1,0,-2,0,-1 2,2,0,2,0,1
    source.battery|Battery|p|+,+,0,-2,0,-1 -,−,0,2,0,1
    source.dc|Voltage source, DC|p|+,+,0,-2,0,-1 -,−,0,2,0,1
    source.supply|Power supply unit|p|L,L,-2,-3,-2,-2 N,N,2,-3,2,-2 +,+,-2,3,-2,2 -,−,2,3,2,2
    supply.earth|Protective earth|s|1,1,0,0,0,1
    supply.ground|Ground|s|1,1,0,0,0,1
    supply.line|Live line|s|1,1,0,0,0,-1
    supply.neutral|Neutral|s|1,1,0,0,0,-1
    supply.positive|Plus supply|s|1,1,0,0,0,-1
    supply.zero|0 V|s|1,1,0,0,0,1
    switch|Switch|d|1,13,0,-2,0,-1 2,14,0,2,0,1
    switch.limit|Limit switch|d|1,13,0,-2,0,-1 2,14,0,2,0,1
    switch.temperature|Temperature switch|d|1,13,0,-2,0,-1 2,14,0,2,0,1
    switch.two-way|Two-way switch|d|1,1,0,2,0,1 2,2,-1,-2,-1,-1 3,3,1,-2,1,-1
    terminal|Terminal|p|1,1,0,-1,0,0 2,2,0,1,0,0
    transformer|Transformer|p|1,1,-2,-3,-2,-2 2,2,-2,3,-2,2 3,3,2,-3,2,-2 4,4,2,3,2,2
    transistor.npn|Transistor NPN|p|B,B,-2,0,-1,0 C,C,1,-2,1,-1 E,E,1,2,1,1
    transistor.pnp|Transistor PNP|p|B,B,-2,0,-1,0 C,C,1,2,1,1 E,E,1,-2,1,-1
    valve|Solenoid valve|p|1,A1,0,-2,0,-1 2,A2,0,2,0,1
    """
}

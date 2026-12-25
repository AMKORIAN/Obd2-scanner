import MapKit
func go() async {
 let r = MKDirections.Request()
 r.source = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: -33.8568, longitude: 151.2153)))
 r.destination = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: -33.8915, longitude: 151.2767)))
 r.transportType = .automobile
 do { let x = try await MKDirections(request: r).calculate()
  for s in x.routes[0].steps { let p = s.polyline; let c = p.points()
   print(Int(s.distance), "|", s.instructions, "|", s.notice ?? "", "|", c[0].coordinate, c[p.pointCount-1].coordinate, p.pointCount) }
  print(x.routes[0].distance, x.routes[0].expectedTravelTime, x.routes[0].name)
 } catch { print("ERR", error) }
 exit(0)
}
Task { await go() }
RunLoop.main.run(until: Date().addingTimeInterval(40))

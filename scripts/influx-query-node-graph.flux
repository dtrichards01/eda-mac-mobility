from(bucket: "mac-mobility")
  |> range(start: -1h)
  |> filter(fn: (r) => r._measurement == "namespace_clienttables_networks")
  |> filter(fn: (r) => r._field == "normalized_node")
  |> filter(fn: (r) => r.networks_mac == "aa:c1:ab:9b:01:80")
  |> map(fn: (r) => ({ r with _value:
      if r._value == "leaf-1" then 1
      else if r._value == "leaf-4" then 4
      else 0 }))
  |> keep(columns: ["_time", "_value"])

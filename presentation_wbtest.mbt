///|
test "composition offsets must cover every frame exactly once" {
  let tk = mp_test_track(1, 1000, 3000, 1000, b"")
  let tr = mp_track(mp_boxes(tk[:]).need("trak"))
  let st = mp_boxes(
    mp_join([
      mp_box(b"stts", [mp_be(0), mp_be(1), mp_be(3), mp_be(1000)]),
      mp_box(b"stsz", [mp_be(0), mp_be(5), mp_be(3)]),
    ])[:],
  )
  fn grid(a : Int32, b : Int32, c : Int32) -> Bool raise Invalid {
    let ct = mp_join([
      mp_be(0),
      mp_be(3),
      mp_be(1),
      mp_be(a),
      mp_be(1),
      mp_be(b),
      mp_be(1),
      mp_be(c),
    ])
    tr.presentation_grid(1000L, 1000L, st, ct[:])
  }
  assert_true(grid(1000, 2000, 0))
  assert_false(grid(1000, 2000, 1000))
  assert_false(grid(1000, 2000, 1))
  assert_false(grid(1000, 2000, 2000))
  assert_false(grid(0, 2000, 0))
}

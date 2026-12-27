// Greets the server and counts what comes back. Clay itself calls `update`.
package client

import "../../../../clay"

GREET, ANSWER, NEWS :: 1, 2, 3

main :: proc() {}

answered, news: i32
next: f32

@(export)
start :: proc "contextless" () {
	clay.listen_to_server(proc "contextless" (data: rawptr, message: ^clay.Message) {
		switch message.channel {
		case ANSWER: if message.numbers[0] == 5 && message.text == "こんにちは" { answered += 1 }
		case NEWS: if len(message.text) > 0 { news += 1 }
		}
	})
}

@(export)
update :: proc "contextless" (dt: f32) {
	next -= dt
	if next > 0 || clay.session_state() != .Connected { return }
	next = 0.1
	clay.send_to_server(GREET, {2.5, 7}, "こんにちは")
}

// Whether answers, news and the numbers on the server's object have all arrived.
@(export)
done :: proc "contextless" () -> b32 {
	sign := clay.object3d_get_object_by_name(clay.scene(), "sign")
	if answered < 3 || news < 3 || sign.handle == 0 { return false }
	numbers := clay.object3d_numbers(sign)
	return len(numbers) == 2 && numbers[0] >= 3 && numbers[1] == 7
}

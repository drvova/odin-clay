// Answers each message of a player: to that player alone, to all, and with numbers on an object of the scene.
package server

import "../../../clay"

GREET, ANSWER, NEWS :: 1, 2, 3

main :: proc() {}

sign: clay.Object3D
heard: f32

@(export)
start :: proc "contextless" () {
	sign = clay.object3d_new()
	clay.object3d_set_name(sign, "sign")
	clay.object3d_add(clay.scene(), sign)
	clay.listen_to_players(proc "contextless" (data: rawptr, message: ^clay.Message) {
		if message.channel != GREET || len(message.numbers) != 2 { return }
		heard += 1
		clay.object3d_set_numbers(sign, {heard, message.numbers[1]})
		clay.send_to_player(message.player, ANSWER, {message.numbers[0] * 2}, message.text)
		clay.send_to_all(NEWS, {heard}, clay.player_name(message.player), loose = true)
	})
}

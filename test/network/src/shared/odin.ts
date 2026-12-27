// Written by odin-clay: do not edit. The messages of the Odin programs, and the numbers that they put on objects.
import { RemoteEvent, UnreliableRemoteEvent } from "clay/multiplayer";

export const sure = new RemoteEvent<(channel: number, numbers: number[], text: string) => void>("OdinSure");
export const loose = new UnreliableRemoteEvent<(channel: number, numbers: number[], text: string) => void>("OdinLoose");

declare module "three" { interface UserData { odin?: number[] } }

// A worker that runs programs, started by boot.js
import { message } from "./proc.js";

onmessage = (e) => message(e.data, (m) => postMessage(m));

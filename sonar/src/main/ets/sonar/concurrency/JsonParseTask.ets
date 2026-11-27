@Concurrent
export function parseJsonTextConcurrent(text: string): Object {
  return JSON.parse(text) as Object;
}

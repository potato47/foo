import FooCLIKit

@main
enum Entry {
    static func main() async {
        await FooCLI.start()
    }
}

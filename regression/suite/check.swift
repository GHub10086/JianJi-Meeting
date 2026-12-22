import Foundation
func check(_ id:String,_ ok:Bool,_ evidence:String){
    print("\(id)\t\(ok ? "PASS" : "FAIL")\t\(evidence.replacingOccurrences(of:"\n",with:" / "))")
}

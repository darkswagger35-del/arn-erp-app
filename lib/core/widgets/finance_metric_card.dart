import 'package:flutter/material.dart';

class FinanceMetricCard extends StatelessWidget {
 const FinanceMetricCard({super.key,required this.title,required this.value,required this.detail,required this.icon,required this.color});
 final String title,value,detail;
 final IconData icon;
 final Color color;
 @override Widget build(BuildContext context)=>Container(
  padding:const EdgeInsets.symmetric(horizontal:14,vertical:12),
  decoration:BoxDecoration(borderRadius:BorderRadius.circular(14),gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[color,Color.lerp(color,const Color(0xff101c55),.38)!])),
  child:Row(children:[CircleAvatar(radius:19,backgroundColor:Colors.white24,child:Icon(icon,color:Colors.white,size:20)),const SizedBox(width:10),
   Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
    Text(title,style:const TextStyle(color:Colors.white,fontSize:13,fontWeight:FontWeight.w700),maxLines:1,overflow:TextOverflow.ellipsis),
    FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:Text(value,style:const TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.w900))),
    Text(detail,style:const TextStyle(color:Colors.white,fontSize:11),maxLines:2,overflow:TextOverflow.ellipsis)
   ]))
  ]));
}

import 'package:flutter/material.dart';
ThemeData phase19Theme(BuildContext context) {
 final base=Theme.of(context);
 const blue=Color(0xFF0756B8);
 final border=OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:const BorderSide(color:Color(0xFFD5E4F8)));
 return base.copyWith(scaffoldBackgroundColor:const Color(0xFFF1F5FC),colorScheme:base.colorScheme.copyWith(primary:blue),appBarTheme:base.appBarTheme.copyWith(backgroundColor:blue,foregroundColor:Colors.white),cardTheme:base.cardTheme.copyWith(color:Colors.white,elevation:0,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(16),side:const BorderSide(color:Color(0xFFDCE7F5)))),inputDecorationTheme:base.inputDecorationTheme.copyWith(filled:true,fillColor:Colors.white,border:border,enabledBorder:border,contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:14)),filledButtonTheme:FilledButtonThemeData(style:FilledButton.styleFrom(backgroundColor:blue,foregroundColor:Colors.white,padding:const EdgeInsets.symmetric(horizontal:20,vertical:14),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12)))));
}

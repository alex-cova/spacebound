/** Signs a document with the XML signatures of `java.xml.crypto`, and verifies it. */
import javax.xml.crypto.dsig.*; import javax.xml.crypto.dsig.dom.*; import javax.xml.crypto.dsig.keyinfo.*; import javax.xml.crypto.dsig.spec.*;
import javax.xml.parsers.*; import java.security.*; import java.util.*;
public class XmlSignatures { public static void main(String[] args) throws Exception {
 var f=XMLSignatureFactory.getInstance("DOM"); System.out.println(f.getMechanismType()+" "+f.getProvider().getName());
 var dbf=DocumentBuilderFactory.newInstance(); dbf.setNamespaceAware(true);
 var doc=dbf.newDocumentBuilder().parse(new java.io.ByteArrayInputStream("<a><b>hi</b></a>".getBytes()));
 var g=KeyPairGenerator.getInstance("RSA"); g.initialize(2048); var kp=g.generateKeyPair();
 var ref=f.newReference("",f.newDigestMethod(DigestMethod.SHA256,null),List.of(f.newTransform(Transform.ENVELOPED,(TransformParameterSpec)null)),null,null);
 var si=f.newSignedInfo(f.newCanonicalizationMethod(CanonicalizationMethod.INCLUSIVE,(C14NMethodParameterSpec)null),f.newSignatureMethod(SignatureMethod.RSA_SHA256,null),List.of(ref));
 f.newXMLSignature(si,null).sign(new DOMSignContext(kp.getPrivate(),doc.getDocumentElement()));
 var n=doc.getElementsByTagNameNS(XMLSignature.XMLNS,"Signature").item(0);
 var ctx=new DOMValidateContext(kp.getPublic(),n); System.out.println(f.unmarshalXMLSignature(ctx).validate(ctx));
 System.out.println(doc.getElementsByTagNameNS(XMLSignature.XMLNS,"DigestValue").item(0).getTextContent());
}}
